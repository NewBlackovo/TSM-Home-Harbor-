#Requires -Version 7.2
# HH-02, HH-03, HH-08, HH-10, HH-12. Only inside campaign_case.ps1's isolated Full process.
# Isolated module for delivery, generated station for paid construction. No live network.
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

# Reconcile the saved account entries to actual entities. Transfer the produced
# item to a character, sync the leftovers, then re-enter to detect duplicate delivery.
$stationEnter.Invoke($rgoods,@($stationShip,$rsite))
$delivered = @($stationLocker.OwnInventory.AllItems | ForEach-Object { $_.Prefab.Identifier.Value })
if ($delivered.Count -ne 6 -or $lot.Value -notin $delivered -or $backpack.Value -notin $delivered -or
    @($delivered | Where-Object { $_ -eq $blank.Value }).Count -ne 2 -or
    @($delivered | Where-Object { $_ -eq $fabric.Value }).Count -ne 2) {
    throw 'Generated goods failed to arrive in the receiving locker'
}
$collected = $stationLocker.OwnInventory.AllItems | Where-Object { $_.Prefab.Identifier -eq $backpack }
if (!$worker.Inventory.TryPutItem($collected,$worker,$collected.AllowedSlots,$false,$false,$true,$false,$false)) { throw 'Workstation output pickup failed' }
$stationExit.Invoke($rgoods,@($stationShip,$rsite,$false))
$stationEnter.Invoke($rgoods,@($stationShip,$rsite))
$left = @($stationLocker.OwnInventory.AllItems)
$loadedPacks = @($stationItemType::ItemList | Where-Object { $_.Prefab.Identifier -eq $backpack })
if ($left.Count -ne 5 -or $lot -notin $left.Prefab.Identifier -or
    $rgoods.CountItems($blank) -ne 2 -or $rgoods.CountItems($fabric) -ne 2 -or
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

# Generate a separate, ordinary outpost to receive the real expansion. Set both
# random streams for a reproducible initial layout, not a fabricated neighbor.
$seedType = Get-TestType Rand
$seedType.GetMethod('SetSyncedSeed',$static).Invoke($null,@(501))
$seedType.GetMethod('SetLocalRandom',$static).Invoke($null,@(501))
$generation = (Get-TestType OutpostGenerationParams)::OutpostParams | Where-Object {$_.Identifier.Value -eq 'outpost'}
$og = Get-TestType OutpostGenerator
$generate = $og.GetMethods($static).Where({$_.Name -eq 'Generate' -and $_.GetParameters()[1].Name -eq 'locationType' -and $_.GetParameters().Count -eq 4})[0]
$originType = (Get-TestType LocationType)::Prefabs | Where-Object Identifier -eq 'outpost'
$town = $generate.Invoke($null,@($generation.psobject.BaseObject,$originType.psobject.BaseObject,$false,$false))
$moduleCount = $town.OutpostModules.Count
foreach ($name in 'TSMHH_ManufacturingRoom','TSMHH_ProcessingDepot') {
    if ($name -in $town.OutpostModules.Info.Name) { throw "Unpurchased module in generated station: $name" }
    if (@($stationInfoType::SavedSubmarines | Where-Object Name -eq $name).Count -ne 1) {
        throw "Module not registered exactly once for station reload: $name"
    }
}
$getSide = $og.GetMethod('GetGapPosition',$static)
$validGap = $builder.GetMethod("IsValidGapForModulePlacement",$static)
$leftGaps = @((Get-TestType Gap)::GapList | Where-Object {
    $_.Submarine -eq $town -and !$_.IsRoomToRoom -and $_.IsHorizontal -and
    $validGap.Invoke($null,(,$_.psobject.BaseObject)) -and
    $getSide.Invoke($null,(,$_.psobject.BaseObject)).ToString() -eq 'Left'
} | Sort-Object { $_.Rect.X })
$stationGap = $leftGaps[0]
if (!$stationGap -or $moduleCount -lt 2) { throw 'Station generator did not produce an available left exterior door' }
$side = $getSide.Invoke($null,(,$stationGap.psobject.BaseObject))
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

# The native category cap and campaign serializer consult the current level.
$levelType = Get-TestType Level
$stationLevel = $levelType.GetConstructors($instance)[0].Invoke((,$location.LevelData))
$levelType.GetProperty('StartOutpost',$instance).SetValue($stationLevel,$town)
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

# Persist the finished order, then run DLC's own load path. The artificial level
# supplies the ownership context but has no generated terrain; avoid sampling it
# while physical gaps are being rebuilt by the level loader.
$stationComplete = Join-Path $game 'Data/Saves/completed.xml'
$session.Save($stationComplete,$false)
$levelType.GetProperty('Loaded',$static).SetValue($null,$null)
$ownedParams = (Get-TestType OutpostGenerationParams)::OutpostParams | Where-Object Identifier -eq 'playeroutpost'
$completed = $builder.GetMethod('LoadOutpost',$static).Invoke($null,@(
    $ownedParams.psobject.BaseObject,$site,$false,$false))
$last = $completed.OutpostModules | Where-Object Category -eq 'tsmhh_manufacturing'
if ($completed.OutpostModules.Count -ne ($moduleCount + 1) -or @($last).Count -ne 1 -or
    $site.PendingOutpostModules.Count -or !$last.ThisGap.IsRoomToRoom -or
    !$last.PreviousGap.IsRoomToRoom -or !$last.HallwayEntities.Count) {
    throw 'Finished room missing, duplicated or not connected'
}
$roomItems = @($last.Entities | Where-Object { $_.GetType().Name -eq 'Item' })
$inLocker = $roomItems | Where-Object { $_.Prefab.Identifier.Value -eq 'tsmhh_room_receiving' }
if ($roomItems.Count -ne $stationItems.Count -or !$inLocker.OwnInventory -or
    'tsmhh_room_slot' -notin $roomItems.Prefab.Identifier.Value -or
    'tsmhh_room_research' -notin $roomItems.Prefab.Identifier.Value) {
    throw 'Construction dropped room hardware'
}

# Use the actual human AI pathfinder (including door access checks). This measures
# route availability from an adjoining module, not autonomous walking or job search.
$toWaypoint = $last.Entities | Where-Object {
    $_.GetType().Name -eq 'WayPoint' -and $_.SpawnType -eq 'Path'
} | Sort-Object { [Math]::Abs($_.WorldPosition.X - $inLocker.WorldPosition.X) } | Select-Object -First 1
$fromWaypoint = $last.PreviousModule.Entities | Where-Object {
    $_.GetType().Name -eq 'WayPoint' -and $_.CurrentHull -and $_.SpawnType -eq 'Path'
} | Sort-Object {
    [Math]::Pow($_.WorldPosition.X - $toWaypoint.WorldPosition.X,2) +
    [Math]::Pow($_.WorldPosition.Y - $toWaypoint.WorldPosition.Y,2)
} | Select-Object -First 1
$trainee = $charMethod.Invoke($null,@('human',$fromWaypoint.WorldPosition,'tsmhh-trainee',$null,[uint16]0,$false,$true,$false,$null,$true,$false,$false))
$credential = $items | Where-Object Identifier -eq 'idcard'
$badge = $stationItemType.GetConstructors($instance)[0].Invoke(@(
    $credential.psobject.BaseObject,$fromWaypoint.Position,$completed,[uint16]0,$true))
if (!$trainee.Inventory.TryPutItem($badge,$trainee,$badge.AllowedSlots,$false,$false,$true,$false,$false)) {
    throw 'Failed to equip crew access card'
}
$pf = $trainee.AIController.PathSteering.PathFinder
$pathType = Get-TestType PathFinder
$allNodes = $pathType.GetField('nodes',$instance).GetValue($pf)
$src = $allNodes | Where-Object Waypoint -eq $fromWaypoint
$dest = $allNodes | Where-Object Waypoint -eq $toWaypoint
$find = $pathType.GetMethods($instance).Where({ $_.Name -eq 'FindPath' -and $_.GetParameters().Length -eq 6 })[0]
$lengths = foreach ($path in @(@($src,$dest),@($dest,$src))) {
    $route = $find.Invoke($pf,@($path[0].psobject.BaseObject,$path[1].psobject.BaseObject,$null,'DLC delivery',[single]0,[single]0))
    if (!$route -or $route.Unreachable -or $route.HasOutdoorsNodes -or $route.Nodes.Count -lt 2) {
        throw 'Human AI could not traverse the new manufacturing hallway'
    }
    $route.Nodes.Count
}
$sType.GetMethod('SaveCurrentOutpost',$instance).Invoke($site,(,$completed))
$savedRoom = @($site.OutpostEntitiesElement.Elements('PlacedModule') | Where-Object {
    $_.Attribute('Category').Value -eq 'tsmhh_manufacturing'
})
$levelType.GetProperty('StartOutpost',$instance).SetValue($stationLevel,$completed)
$levelType.GetProperty('Loaded',$static).SetValue($null,$stationLevel)
if ($savedRoom.Count -ne 1 -or !$atCap.Invoke($null,@($room.psobject.BaseObject,$site)) -or
    $worker.Wallet.Balance -ne $beforeWallet - $room.Price -or $campaign.Bank.Balance -ne $beforeBank) {
    throw 'Completed manufacturing room lost, uncounted or charged twice'
}
"DLC completed: $moduleCount -> $($completed.OutpostModules.Count) modules, neighbor $($last.PreviousModule.Info.Name), indoor human AI routes $($lengths -join '/')"
