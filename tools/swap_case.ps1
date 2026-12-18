#Requires -Version 7.2
# HH-11. Run after station_case.ps1 in the throwaway server fixture.
if ($Case -ne 'Full' -or !$completed -or $session.StartLocation -ne $location) { throw 'Missing station context' }
$swapStorageType = Get-DlcType ItemSwapStorage
$swapCtor = (Get-DlcType 'OutpostBuilder+SwapOutpostItemData').GetConstructors($instance)[0]
$swapAction = $builder.GetMethod('SwapOutpostItem',$static)
$swapPrice = $builder.GetMethod('GetPriceForItemSwap',$static)
$refreshGenerators = (Get-DlcType EconomyHooks).GetMethod('RefreshResourceGenerators',$static)
$workstations = (Get-DlcType WorkstationComponent).GetField('WorkstationComponents',$static).GetValue($null)
$components = (Get-DlcType ResourceGeneratorBaseComponent).GetField('ResourceGeneratorComponents',$static).GetValue($null)

function Get-SwapStorage($forCampaign) {
    $storagePair = @($forCampaign,$null)
    if (!$swapStorageType.GetMethod('TryGetItemSwapStorageForCampaign',$static).Invoke($null,$storagePair)) {
        throw 'Missing item swap storage'
    }
    return $storagePair[1]
}
function Get-BayWorkstation($fixtureItem) {
    $fixtureItem.Components | Where-Object { $_.GetType().Name -eq 'WorkstationComponent' }
}
function Get-ModuleItems($placed,[string]$identifier) {
    $placed.Entities | Where-Object { $_.Prefab.Identifier.Value -eq $identifier -and !$_.Removed }
}
function Invoke-StationSwap($placed,$source,[string]$target,[int]$expectedPrice) {
    $origin = $source.Position
    $prefab = $added | Where-Object { $_.Identifier.Value -eq $target }
    if (!$prefab -or !$placed.Entities.Contains($source) -or
        $swapPrice.Invoke($null,@($prefab.psobject.BaseObject)) -ne $expectedPrice) {
        throw "Unexpected item or quote: $target"
    }
    $cash = $worker.Wallet.Balance
    $bank = $campaign.Bank.Balance
    $request = $swapCtor.Invoke(@($source.ID,$ids[$target]))
    $server.ConnectedClients.Add($owner)
    try { $null = $swapAction.Invoke($null,@($request,$owner)) }
    finally { $null = $server.ConnectedClients.Remove($owner) }
    $installed = Get-ModuleItems $placed $target | Where-Object Position -eq $origin
    if (!$source.Removed -or $placed.Entities.Contains($source) -or @($installed).Count -ne 1 -or
        $worker.Wallet.Balance -ne ($cash - $expectedPrice) -or $campaign.Bank.Balance -ne $bank) {
        throw "Wrong swap debit, position or entity count: $target"
    }
    return $installed
}
function Read-StationSnapshot([string]$name,[switch]$Archive) {
    # Re-parse the campaign before loading its placed modules. This requires
    # actual OutpostModule registrations; a live SubmarineInfo can mask a lost room.
    if ($Archive) {
        $copy = (Open-CampaignCheckpoint $name).Campaign
    } else {
        $path = Join-Path $game "Data/Saves/$name.xml"
        $session.Save($path,$false)
        $doc = [Xml.Linq.XDocument]::Load($path)
        $copy = (Get-TestType MultiPlayerCampaign).GetMethod('LoadNew',$static).Invoke(
            $null,@($doc.Root.Element('MultiPlayerCampaign')))
    }
    $savedSite = $getSite.Invoke($null,@($copy.Map.CurrentLocation))
    $levelType.GetProperty('Loaded',$static).SetValue($null,$null)
    try {
        $rebuilt = $builder.GetMethod('LoadOutpost',$static).Invoke($null,@(
            $ownedParams.psobject.BaseObject,$savedSite,$false,$false))
    } finally { $levelType.GetProperty('Loaded',$static).SetValue($null,$stationLevel) }
    return @{Station=$rebuilt;Site=$savedSite;Storage=(Get-SwapStorage $copy)}
}

$bay = Get-ModuleItems $last 'tsmhh_room_slot'
$swapStorage = Get-SwapStorage $campaign
$startCash = $worker.Wallet.Balance
$startBank = $campaign.Bank.Balance
# A real inventory object in the fixed cabinet, independent of the removable bay.
$lotPrefab = $items | Where-Object { $_.Identifier -eq $lot }
$sentinel = $stationItemType.GetConstructors($instance)[0].Invoke(@(
    $lotPrefab.psobject.BaseObject,$inLocker.Position,$completed,[uint16]0,$true))
if (!$inLocker.OwnInventory.TryPutItem($sentinel,$null,$sentinel.AllowedSlots,$false,$false,$true,$false,$false)) {
    throw 'Cannot stock the fixed locker'
}

# Keep a second manager in the roster to avoid the no-admin permission fallback.
$observer = [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($clientType)
$observer.Permissions = $owner.Permissions
$connection = $clientType.GetProperty('Connection',$instance)
$pipe = (Get-TestType Networking.PipeConnection).GetConstructors($instance)[0].Invoke((,$null))
$connection.SetValue($owner,$pipe)
$server.ConnectedClients.Add($observer)
$server.ConnectedClients.Add($owner)
try {
    $owner.Permissions = [Enum]::ToObject((Get-TestType Networking.ClientPermissions),0)
    if ($builder.GetMethod('AllowedToManageOutpost',$static).Invoke($null,@($owner))) { throw 'Not a guest' }
    $denied = $swapCtor.Invoke(@($bay.ID,$ids['tsmhh_forming_insert']))
    $swapAction.Invoke($null,@($denied,$owner))
    if ($bay.Removed -or $worker.Wallet.Balance -ne $startCash -or $campaign.Bank.Balance -ne $startBank) {
        throw 'Unauthorized swap modified bay or funds'
    }
} finally {
    $owner.Permissions = $observer.Permissions
    $connection.SetValue($owner,$null)
    $null = $server.ConnectedClients.Remove($owner)
    $null = $server.ConnectedClients.Remove($observer)
}
$firstBay = Invoke-StationSwap $last $bay 'tsmhh_forming_insert' 76
$oldWork = Get-BayWorkstation $firstBay
$oldGen = $workerGenerator.GetValue($oldWork.psobject.BaseObject)
$project = Get-ConversionKey $roomFile 'tsmhh_forming_insert' 'tsmhh_blank'
if (!$oldGen.SetConversionState($project,$state)) { throw 'Bay project unavailable' }
$dwellerManager = $site.DwellerManager
$dwellerManager.GetType().GetMethod('AddDweller',$instance).Invoke($dwellerManager,@($trainee,$false,$false))
$resident = $dwellerManager.FindDwellerInfo($trainee)
$unassignedId = $resident.AssignedWorkstationId
$refreshGenerators.Invoke($null,@($completed,$site))
$dwellerManager.AssignCharacterToWorkstation($trainee,$oldWork.UniqueId,$false,$null)
if ($dwellerManager.GetAssignedWorkstation($trainee) -ne $oldWork -or !$oldGen.IsActive -or
    !$site.ResourceGenerators.Contains($oldGen) -or !$trainee.AIController.ObjectiveManager.CurrentOrders.Count) {
    throw 'Failed to staff a purchased bay'
}
$guard = $null
if (Test-Path "$game/Freight/Server.dll") {
    foreach ($name in "MonoMod.Utils","MonoMod.Backports","0Harmony") { $null=[Reflection.Assembly]::LoadFrom("$game/$name.dll") }
    $opsAssembly=[Reflection.Assembly]::LoadFrom("$game/Freight/Server.dll")
    $guard=$opsAssembly.GetType('TsmHarbor.SwapGuard',$true)
    $busyRequest=$swapCtor.Invoke(@($firstBay.ID,$ids['tsmhh_armor_insert']))
    if (!$guard::Occupied($firstBay) -or $guard::BeforePurchase($busyRequest)) {throw 'Occupied swap not blocked'}
}
# Release through the resident manager while the old workstation still exists.
$dwellerManager.AssignCharacterToWorkstation($trainee,$unassignedId,$false,$null)
if ($oldGen.IsActive -or $oldWork.AssignedNPCCount -or $dwellerManager.GetAssignedWorkstation($trainee) -or
    $trainee.AIController.ObjectiveManager.CurrentOrders.Count -or !$resident.SkillToGainPerWorldStep.IsEmpty) {
    throw 'Old duty, job or skill survived explicit unassignment'
}
if ($guard) {
    if ($guard::Occupied($firstBay) -or !$guard::BeforePurchase($busyRequest)) {throw 'Vacant swap blocked'}
    'HH swap guard PASS for occupied and released station'
}
$secondBay = Invoke-StationSwap $last $firstBay 'tsmhh_armor_insert' 115
$empty = Invoke-StationSwap $last $secondBay 'tsmhh_room_slot' 0
$refreshGenerators.Invoke($null,@($completed,$site))
if ($workstations.Contains($oldWork) -or $components.Contains($oldWork) -or
    $site.ResourceGenerators.Contains($oldGen) -or $sentinel.ParentInventory -ne $inLocker.OwnInventory) {
    throw 'Replaced bay still registered or locker changed'
}
$dwellerManager.GetType().GetMethod('SaveCurrentOutpostNPCs',$instance).Invoke($dwellerManager,@($completed))
$stationStep.Invoke($null,@($map,$campaign))
$swapSnapshot = Read-StationSnapshot 'uninstalled'
$copyBay = $swapSnapshot.Station.OutpostModules | Where-Object Category -eq 'tsmhh_manufacturing'
$copyLocker = Get-ModuleItems $copyBay 'tsmhh_room_receiving'
$people = @($swapSnapshot.Site.DwellerManager.DwellerInfos)
if ($swapSnapshot.Station.OutpostModules.Count -ne $completed.OutpostModules.Count -or
    @(Get-ModuleItems $copyBay 'tsmhh_room_slot').Count -ne 1 -or
    $lot -notin $copyLocker.OwnInventory.AllItems.Prefab.Identifier -or
    $people.Count -ne 1 -or $people[0].AssignedWorkstationId -ne $unassignedId -or
    !$people[0].SkillToGainPerWorldStep.IsEmpty -or
    @($swapSnapshot.Site.ResourceGenerators | Where-Object { $_.ItemPrefabIdentifier.Value -like 'tsmhh_*_insert' }).Count) {
    throw 'Uninstalled bay, character or locker did not persist across station reload'
}
foreach ($stashed in $firstBay.Prefab,$secondBay.Prefab) {
    if ($swapSnapshot.Storage.GetItemCount($stashed) -ne 1) { throw 'Lost stored hardware on reload' }
}
$refitted = Invoke-StationSwap $last $empty 'tsmhh_forming_insert' 0
$refitWork = Get-BayWorkstation $refitted
$refitGen = $workerGenerator.GetValue($refitWork.psobject.BaseObject)
if ($refitGen.IsActive -or $refitWork.AssignedNPCCount -or $refitGen.GetConversionState($project) -eq $state -or
    $swapStorage.GetItemCount($firstBay.Prefab) -or $swapStorage.GetItemCount($secondBay.Prefab) -ne 1 -or
    $worker.Wallet.Balance -ne ($startCash - 191) -or $campaign.Bank.Balance -ne $startBank) {
    throw 'Stored hardware charged twice or reused the old job'
}
'Swap: denied guest, 76 + 115 paid, resident released, empty bay and stocked locker restored, free refit'

& (Join-Path $PSScriptRoot 'depot_case.ps1')
