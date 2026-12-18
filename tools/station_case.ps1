#Requires -Version 7.2
# HH-02, HH-03, HH-08, HH-10, HH-12. Only inside campaign_case.ps1's isolated Full process.
# A single copy of the module plays the role of a station. No live round or network.
if ($Case -ne 'Full' -or !$rsite -or !$rgoods) { throw 'Expected the full campaign fixture' }

$stationInfoType = Get-TestType 'SubmarineInfo'
$stationPath = 'LocalMods/TSMHomeHarbor/Map/TSMHH_ManufacturingRoom.sub'
$stationInfo = $stationInfoType.GetConstructors($instance).Where({ $_.GetParameters().Length -eq 5 })[0].Invoke(@($stationPath,$null,$null,$true,$false))
$shipType = Get-TestType 'Submarine'
$stationItemType = Get-TestType 'Item'
# Change the in-memory ship type only, retaining every unmodified module component.
$stationInfoType.GetProperty('Type',$instance).SetValue($stationInfo,[Enum]::Parse($stationInfo.Type.GetType(),'Outpost'))
$stationShip = $shipType::Load($stationInfo,$false,$null)
$stationItems = @($stationItemType::ItemList | Where-Object Submarine -eq $stationShip)
$stationLocker = $stationItems | Where-Object { $_.Prefab.Identifier.Value -eq 'tsmhh_room_receiving' }
$stationDesk = $stationItems | Where-Object { $_.Prefab.Identifier.Value -eq 'tsmhh_room_research' }
$stationWork = $stationLocker.Components | Where-Object { $_.GetType().Name -eq 'WorkstationComponent' }
$stationEnter = $rgoods.GetType().BaseType.GetMethod('OnOutpostEntered',$instance)
$stationExit = $rgoods.GetType().BaseType.GetMethod('OnOutpostExited',$instance)
if ($stationItems.Count -ne 31 -or !$stationWork -or !$stationDesk) { throw 'Incomplete DLC station' }

# Spawn a human with a real AI controller and directly assign the receiving job.
# Do not force the workstation's activation flag. No arrival path or autonomous job search.
$characterType = Get-TestType Character
$charMethod = $characterType.GetMethods($static).Where({ $_.Name -eq 'Create' -and $_.GetParameters()[0].ParameterType.Name -eq 'String' })[0]
$worker = $charMethod.Invoke($null,@('human',$stationLocker.WorldPosition,'tsmhh-worker',$null,[uint16]0,$false,$true,$false,$null,$true,$false,$false))
$workerGenerator = $stationWork.GetType().BaseType.GetProperty('ResourceGenerator',$instance)
function Test-StationActive {
    $workerGenerator.GetValue($stationWork.psobject.BaseObject).IsActive
}
if (!$worker.AIController -or (Test-StationActive)) { throw 'Unexpected unstaffed workstation' }
$stationWork.AssignCharacter($worker)
if (!$stationWork.HasCharacterAssigned($worker) -or !(Test-StationActive) -or
    $stationWork.AssignedNPCCount -ne 1) { throw 'Workstation failed to activate on assignment' }

# Reconcile the two saved account entries to actual entities. Transfer the produced
# item to a character, sync the leftovers, then re-enter to detect duplicate delivery.
$stationEnter.Invoke($rgoods,@($stationShip,$rsite))
$delivered = @($stationLocker.OwnInventory.AllItems | ForEach-Object { $_.Prefab.Identifier.Value })
if ($delivered.Count -ne 2 -or $lot.Value -notin $delivered -or $backpack.Value -notin $delivered) {
    throw 'Generated goods failed to arrive in the receiving locker'
}
$collected = $stationLocker.OwnInventory.AllItems | Where-Object { $_.Prefab.Identifier -eq $backpack }
if (!$worker.Inventory.TryPutItem($collected,$worker,$collected.AllowedSlots,$false,$false,$true,$false,$false)) { throw 'Workstation output pickup failed' }
$stationExit.Invoke($rgoods,@($stationShip,$rsite,$false))
$stationEnter.Invoke($rgoods,@($stationShip,$rsite))
$left = @($stationLocker.OwnInventory.AllItems)
$loadedPacks = @($stationItemType::ItemList | Where-Object { $_.Prefab.Identifier -eq $backpack })
if ($left.Count -ne 1 -or $left[0].Prefab.Identifier -ne $lot -or
    $collected.ParentInventory -ne $worker.Inventory -or $loadedPacks.Count -ne 1 -or
    $rgoods.CountItems($lot) -ne 1 -or $rgoods.CountItems($backpack) -ne 0) {
    throw 'Stock disagrees with the locker or carrier after re-entry'
}
$stationWork.UnassignCharacter($worker)
if ($stationWork.AssignedNPCCount -or (Test-StationActive)) { throw 'Workstation still active after removal' }
'Station: human assignment, physical production delivery, transfer, re-entry and unassignment passed'

# Load the campaign submarine to supply materials. A local Client shell allows
# the server's purchase checks to debit the worker wallet in this throwaway process.
$stationBoat = $shipType::Load($session.SubmarineInfo,$false,$null)
$shipType.GetProperty('MainSub',$static).SetValue($null,$stationBoat)
$clientType = Get-TestType Networking.Client
$owner = [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($clientType)
$owner.Permissions = [Enum]::Parse((Get-TestType Networking.ClientPermissions),'ManageCampaign')
$clientType.GetField('character',$instance).SetValue($owner,$worker)
$entityType = Get-TestType Entity
$entityType::Spawner = (Get-TestType EntitySpawner).GetConstructors($instance)[0].Invoke(@())
$placement = $builder.GetMethod('TryPlaceModule',$static)
$stationGap = (Get-TestType Gap)::GapList | Where-Object Submarine -eq $stationShip | Select-Object -First 1
$side = (Get-TestType OutpostGenerator).GetMethod('GetGapPosition',$static).Invoke($null,(,$stationGap.psobject.BaseObject))
$joinGap = $room.Gaps | Where-Object Position -ne $side | Select-Object -First 1
$placeInputs = @($site,$room.psobject.BaseObject,$joinGap.psobject.BaseObject,$stationGap.psobject.BaseObject,[single]0,$false,$owner)
$checkPurchase = $builder.GetMethod('CanPurchase',$static)
$purchaseInputs = @($room.psobject.BaseObject,$site,$owner)
$worker.Wallet.Give(4000)
$beforeWallet = $worker.Wallet.Balance
$beforeBank = $campaign.Bank.Balance
$server.ConnectedClients.Add($owner)
try {
    if ($checkPurchase.Invoke($null,$purchaseInputs) -or $placement.Invoke($null,$placeInputs) -or
        $worker.Wallet.Balance -ne $beforeWallet -or $site.PendingOutpostModules.Count) {
        throw 'Purchase accepted or charged with no materials'
    }
    $stationBoatHull = (Get-TestType Hull)::HullList | Where-Object Submarine -eq $stationBoat | Select-Object -First 1
    $stationResources = @()
    $construction = @{constructionmaterials=2;fpgacircuit=2;steel=3}
    foreach ($key in $construction.Keys) {
        $prefab = $items | Where-Object { $_.Identifier.Value -eq $key }
        for ($n = 0; $n -lt $construction[$key]; $n++) {
            $rawItem = $stationItemType.GetConstructors($instance)[0].Invoke(@($prefab.psobject.BaseObject,$stationBoatHull.Position,$stationBoat,[uint16]0,$true))
            $stationResources += $rawItem
        }
    }
    if (!$checkPurchase.Invoke($null,$purchaseInputs) -or !$placement.Invoke($null,$placeInputs)) {
        throw 'Native purchase failed despite available funds, research and materials'
    }
} finally {
    $null = $server.ConnectedClients.Remove($owner)
}
$pendingRoom = $site.PendingOutpostModules[0]
if ($site.PendingOutpostModules.Count -ne 1 -or $pendingRoom.TimeStepsRemainingToBuild -ne 2 -or
    $pendingRoom.ItemsTakenToBuild.Length -ne 7 -or $worker.Wallet.Balance -ne $beforeWallet - $room.Price -or
    $campaign.Bank.Balance -ne $beforeBank) { throw 'Construction order or payment mismatch' }
foreach ($inputItem in $stationResources) {
    if (!$entityType::Spawner.IsInRemoveQueue($inputItem)) { throw 'Missing material debit' }
}
$entityType::Spawner.Update($false)
if (@($stationResources | Where-Object { !$_.Removed }).Count) { throw 'Undebited building supplies' }

# The native category cap consults Level.Loaded.StartOutpost. Supply the level
# context only for this check. Use the real campaign map for construction progress.
$levelType = Get-TestType Level
$stationLevel = $levelType.GetConstructors($instance)[0].Invoke((,$location.LevelData))
$levelType.GetProperty('StartOutpost',$instance).SetValue($stationLevel,$stationShip)
$levelType.GetProperty('StartLocation',$instance).SetValue($stationLevel,$location)
$levelType.GetProperty('Loaded',$static).SetValue($null,$stationLevel)
$atCap = $builder.GetMethod('MaximumNumberOfModulesInCategoryReached',$static)
if (!$atCap.Invoke($null,@($room.psobject.BaseObject,$site))) { throw 'Pending room does not count towards cap' }
$stationStep = $sType.GetMethod('OnProgressWorld',$static)
$stationStep.Invoke($null,@($map,$campaign))
if ($pendingRoom.TimeStepsRemainingToBuild -ne 1 -or $pendingRoom.IsReadyToBuild) { throw 'Room ready too soon' }
$stationIntermediate = Join-Path $game 'Data/Saves/building.xml'
$session.Save($stationIntermediate,$false)
$buildXml = [Xml.Linq.XDocument]::Load($stationIntermediate)
$interCampaign = (Get-TestType MultiPlayerCampaign).GetMethod('LoadNew',$static).Invoke($null,@($buildXml.Root.Element('MultiPlayerCampaign')))
$interSite = $getSite.Invoke($null,@($interCampaign.Map.CurrentLocation))
$interOrder = $interSite.PendingOutpostModules[0]
if ($interSite.PendingOutpostModules.Count -ne 1 -or $interOrder.TimeStepsRemainingToBuild -ne 1 -or
    $interOrder.ModulePrefab.Identifier -ne $room.Identifier -or $interOrder.GapId -ne $pendingRoom.GapId -or
    $interOrder.ItemsTakenToBuild.Length -ne 7) { throw 'Pending construction reload failed' }

# Continue the active campaign. The separately parsed save above has no loaded round.
$stationStep.Invoke($null,@($map,$campaign))
if ($pendingRoom.TimeStepsRemainingToBuild -ne 0 -or !$pendingRoom.IsReadyToBuild -or
    $worker.Wallet.Balance -ne $beforeWallet - $room.Price -or $campaign.Bank.Balance -ne $beforeBank) {
    throw 'Construction failed or charged twice'
}
"Construction: $($room.Price) paid, 7 materials removed, category cap, pending XML and countdown 2 -> 1 -> 0 passed"
