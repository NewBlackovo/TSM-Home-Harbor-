#Requires -Version 7.2
# HH-17/18. Add the optional processing depot to the existing paid room.
if ($Case -ne 'Full' -or !$refitted -or !$depot) { throw 'Missing paid manufacturing room' }
# Seed 501 leaves clear horizontal room by the administrative wing. The
# manufacturing-room exit also accepts a placement, but can hit another hull.
$depotParent = $completed.OutpostModules | Where-Object { $_.Info.Name -eq 'Admin_G2' }
$depotGap = $depotParent.Entities | Where-Object {
    $_.GetType().Name -eq 'Gap' -and !$_.IsRoomToRoom -and $_.IsHorizontal -and
    $validGap.Invoke($null,(,$_.psobject.BaseObject)) -and
    $getSide.Invoke($null,(,$_.psobject.BaseObject)).ToString() -eq 'Left'
} | Select-Object -First 1
$entrance = $depot.Gaps | Where-Object Position -eq 'Right' | Select-Object -First 1
if (!$depotGap -or !$entrance -or $atCap.Invoke($null,@($depot.psobject.BaseObject,$site))) {
    throw 'Incorrect depot access or category limit'
}
$worker.Wallet.Give(4000)
$beforeDepot = $worker.Wallet.Balance
$depotPurchase = @($depot.psobject.BaseObject,$site,$owner)
$depotInputs = @($site,$depot.psobject.BaseObject,$entrance.psobject.BaseObject,$depotGap.psobject.BaseObject,
    [single]0,$false,$owner)
$depotResources = @()
$server.ConnectedClients.Add($owner)
try {
    if ($checkPurchase.Invoke($null,$depotPurchase) -or $placement.Invoke($null,$depotInputs) -or
        $worker.Wallet.Balance -ne $beforeDepot -or $site.PendingOutpostModules.Count) {
        throw 'Depot purchase succeeded with no construction materials'
    }
    $supplies = @{constructionmaterials=3;fpgacircuit=3;steel=5}
    foreach ($id in $supplies.Keys) {
        $partPrefab = $items | Where-Object { $_.Identifier.Value -eq $id }
        for ($i = 0; $i -lt $supplies[$id]; $i++) {
            $depotResources += $stationItemType.GetConstructors($instance)[0].Invoke(@(
                $partPrefab.psobject.BaseObject,$stationBoatHull.Position,$stationBoat,[uint16]0,$true))
        }
    }
    if (!$checkPurchase.Invoke($null,$depotPurchase) -or !$placement.Invoke($null,$depotInputs)) {
        throw 'Unable to buy a separate depot after the manufacturing room'
    }
} finally { $null = $server.ConnectedClients.Remove($owner) }
$entityType::Spawner.Update($false)
$pendingDepot = $site.PendingOutpostModules[0]
if ($site.PendingOutpostModules.Count -ne 1 -or $pendingDepot.TimeStepsRemainingToBuild -ne 3 -or
    !$atCap.Invoke($null,@($depot.psobject.BaseObject,$site)) -or
    $pendingDepot.ItemsTakenToBuild.Length -ne 11 -or @($depotResources | Where-Object { !$_.Removed }).Count -or
    $worker.Wallet.Balance -ne $beforeDepot - 3650 -or $campaign.Bank.Balance -ne $startBank) {
    throw 'Depot cost, cap or material deduction mismatch'
}
foreach ($remaining in 2,1,0) {
    $stationStep.Invoke($null,@($map,$campaign))
    if ($pendingDepot.TimeStepsRemainingToBuild -ne $remaining -or $pendingDepot.IsReadyToBuild -ne ($remaining -eq 0)) {
        throw 'Incorrect depot build time'
    }
}
$refreshGenerators.Invoke($null,@($completed,$site))
$session.Save((Join-Path $game 'Data/Saves/depot-order.xml'),$false)
$levelType.GetProperty('Loaded',$static).SetValue($null,$null)
$expanded = $builder.GetMethod('LoadOutpost',$static).Invoke($null,@(
    $ownedParams.psobject.BaseObject,$site,$false,$false))
$levelType.GetProperty('StartOutpost',$instance).SetValue($stationLevel,$expanded)
$levelType.GetProperty('Loaded',$static).SetValue($null,$stationLevel)
$warehouse = $expanded.OutpostModules | Where-Object Category -eq 'tsmhh_depot'
$workshop = $expanded.OutpostModules | Where-Object Category -eq 'tsmhh_manufacturing'

function Assert-DepotFootprint($station) {
    # Barotrauma hull coordinates extend rightward and down (negative Y).
    # Check actual interiors, including the previous room, not only the door.
    $hulls = @($station.OutpostModules.Entities | Where-Object { $_.GetType().Name -eq 'Hull' })
    foreach ($category in 'tsmhh_manufacturing','tsmhh_depot') {
        $placed = @($station.OutpostModules | Where-Object Category -eq $category)
        if ($placed.Count -ne 1 -or !$placed[0].ThisGap.IsRoomToRoom -or !$placed[0].PreviousGap.IsRoomToRoom) {
            throw "Room missing, duplicated or disconnected: $category"
        }
        $internal = @($placed[0].Entities | Where-Object { $_.GetType().Name -eq 'Hull' })
        if (!$internal.Count) { throw "Room has no hull: $category" }
        foreach ($hull in $internal) {
            $a = $hull.Rect
            foreach ($external in $hulls) {
                if ($external -in $internal) { continue }
                $b = $external.Rect
                if ([Math]::Min($a.Right,$b.Right) -gt [Math]::Max($a.Left,$b.Left) -and
                    [Math]::Min($a.Y,$b.Y) -gt [Math]::Max(($a.Y-$a.Height),($b.Y-$b.Height))) {
                    # Joining doors share a narrow threshold. Every pixel of
                    # permitted overlap must lie inside both physical openings.
                    if (!$placed[0].PreviousModule.Entities.Contains($external)) {
                        throw "$category intersects unrelated hull $($external.ID)"
                    }
                    foreach ($contact in $placed[0].ThisGap.Rect,$placed[0].PreviousGap.Rect) {
                        if ([Math]::Max($a.Left,$b.Left) -lt $contact.Left -or
                            [Math]::Min($a.Right,$b.Right) -gt $contact.Right -or
                            [Math]::Min($a.Y,$b.Y) -gt $contact.Y -or
                            [Math]::Max(($a.Y-$a.Height),($b.Y-$b.Height)) -lt ($contact.Y-$contact.Height)) {
                            throw "$category intersects hull $($external.ID) beyond its door"
                        }
                    }
                }
            }
        }
    }
}
Assert-DepotFootprint $expanded
$twoSlots = @(Get-ModuleItems $warehouse 'tsmhh_depot_slot' | Sort-Object { $_.Position.X })
if ($expanded.OutpostModules.Count -ne ($moduleCount + 2) -or $site.PendingOutpostModules.Count -or
    $twoSlots.Count -ne 2 -or @(Get-ModuleItems $warehouse 'tsmhh_forming_bench').Count -ne 1 -or
    !$atCap.Invoke($null,@($depot.psobject.BaseObject,$site)) -or
    !$atCap.Invoke($null,@($room.psobject.BaseObject,$site))) {
    throw 'The two categories or their hardware did not coexist'
}
$sampleCargo = @{parts='tsmhh_blank';ammo='tsm_9_krmag';gear='tsm_weaponbackpack_new'}
foreach ($key in $sampleCargo.Keys) {
    $locker = Get-ModuleItems $warehouse "tsmhh_depot_$key"
    $samplePrefab = $items | Where-Object { $_.Identifier.Value -eq $sampleCargo[$key] }
    $sample = $stationItemType.GetConstructors($instance)[0].Invoke(@(
        $samplePrefab.psobject.BaseObject,$locker.Position,$expanded,[uint16]0,$true))
    foreach ($wrongKey in $sampleCargo.Keys | Where-Object { $_ -ne $key }) {
        $wrong = Get-ModuleItems $warehouse "tsmhh_depot_$wrongKey"
        if ($wrong.OwnInventory.TryPutItem($sample,$null,$sample.AllowedSlots,$false,$false,$true,$false,$false)) {
            throw "Wrong cabinet $wrongKey accepted $key cargo"
        }
    }
    if ($locker.OwnInventory.Capacity -ne 20 -or
        !$locker.OwnInventory.TryPutItem($sample,$null,$sample.AllowedSlots,$false,$false,$true,$false,$false)) {
        throw "Correct cabinet rejected $key cargo"
    }
}
$precision = Invoke-StationSwap $warehouse $twoSlots[0] 'tsmhh_depot_electronics' 110
$duplicate = Invoke-StationSwap $warehouse $twoSlots[1] 'tsmhh_depot_electronics' 110
if (@(Get-ModuleItems $warehouse 'tsmhh_depot_electronics').Count -ne 2) {
    throw 'Buying a second precision bay replaced the first'
}
$ordnance = Invoke-StationSwap $warehouse $duplicate 'tsmhh_depot_armament' 175
$selection = @{
    tsmhh_depot_electronics=(Get-ConversionKey $roomFile 'tsmhh_depot_electronics' 'tsmhh_circuit')
    tsmhh_depot_armament=(Get-ConversionKey $roomFile 'tsmhh_depot_armament' 'tsmhh_mechanism')
}
foreach ($hardware in $precision,$ordnance) {
    $component = Get-BayWorkstation $hardware
    $generator = $workerGenerator.GetValue($component.psobject.BaseObject)
    if (!$generator.SetConversionState($selection[$hardware.Prefab.Identifier.Value],$state) -or $generator.IsActive) {
        throw 'Unstaffed bay activation or project mismatch'
    }
}
$refreshGenerators.Invoke($null,@($expanded,$site))
$stationStep.Invoke($null,@($map,$campaign))
$depotState = Read-StationSnapshot 'expanded' -Archive
$depotSaved = $depotState.Station.OutpostModules | Where-Object Category -eq 'tsmhh_depot'
$roomSaved = $depotState.Station.OutpostModules | Where-Object Category -eq 'tsmhh_manufacturing'
Assert-DepotFootprint $depotState.Station
if ($depotState.Station.OutpostModules.Count -ne $expanded.OutpostModules.Count -or
    @(Get-ModuleItems $roomSaved 'tsmhh_forming_insert').Count -ne 1 -or
    $lot -notin (Get-ModuleItems $roomSaved 'tsmhh_room_receiving').OwnInventory.AllItems.Prefab.Identifier -or
    @(Get-ModuleItems $depotSaved 'tsmhh_forming_bench').Count -ne 1 -or
    @(Get-ModuleItems $depotSaved 'tsmhh_depot_slot').Count -or
    $depotState.Storage.GetItemCount($precision.Prefab) -ne 1 -or
    $worker.Wallet.Balance -ne ($beforeDepot - 3650 - 110 - 110 - 175) -or $campaign.Bank.Balance -ne $startBank) {
    throw 'Stored module, cargo, investment or hardware mismatch after rebuilding both rooms'
}
foreach ($id in $selection.Keys) {
    $savedGenerator = @($depotState.Site.ResourceGenerators | Where-Object { $_.ItemPrefabIdentifier.Value -eq $id })
    if (@(Get-ModuleItems $depotSaved $id).Count -ne 1 -or $savedGenerator.Count -ne 1 -or
        $savedGenerator[0].IsActive -or $savedGenerator[0].GetConversionState($selection[$id]) -ne $state) {
        throw "Saved bay project mismatch: $id"
    }
}
foreach ($key in $sampleCargo.Keys) {
    $storedCargo = @((Get-ModuleItems $depotSaved "tsmhh_depot_$key").OwnInventory.AllItems)
    if ($storedCargo.Count -ne 1 -or $storedCargo[0].Prefab.Identifier.Value -ne $sampleCargo[$key]) {
        throw "Depot locker lost its cargo: $key"
    }
}
"Depot: 3650 + 11 materials, 3 steps, $($expanded.OutpostModules.Count) modules, 110 + 110 + 175 paid, 3 lockers and both projects restored from archive"

# The DLC can use ordinary steel lockers first. Check the total and second
# admission, not an assumed automatic sorting order among the station cabinets.
$deliveryStation = $depotState.Station
$deliverySite = $depotState.Site
$deliveryGoods = $funds.GetValue($deliverySite.ResourceManager)[$keys['workstation_goods']]
$deliveryGoods.Modify($ids[$sampleCargo.ammo],[single]5)
$expectedCargo = @{tsmhh_supplylot=1;tsmhh_blank=2;tsmhh_fabric=2;tsm_weaponbackpack_new=1}
$expectedCargo.Add($sampleCargo.ammo,5)
$distribution = @{}
foreach ($visit in 1,2) {
    $stationEnter.Invoke($deliveryGoods,@($deliveryStation,$deliverySite))
    $physical = @($stationItemType::ItemList | Where-Object {
        $_.Submarine -eq $deliveryStation -and $expectedCargo.ContainsKey($_.Prefab.Identifier.Value)
    })
    foreach ($id in $expectedCargo.Keys) {
        $stocked = @($physical | Where-Object { $_.Prefab.Identifier.Value -eq $id })
        if ($stocked.Count -ne $expectedCargo[$id] -or @($stocked | Where-Object { !$_.ParentInventory }).Count) {
            throw "Unstored, missing or duplicated station inventory: $id"
        }
        $distribution[$id] = @($stocked | ForEach-Object { $_.ParentInventory.Owner.Prefab.Identifier.Value })
    }
    $stationExit.Invoke($deliveryGoods,@($deliveryStation,$deliverySite,$false))
    foreach ($id in $expectedCargo.Keys) {
        if ($deliveryGoods.CountItems($ids[$id]) -ne $expectedCargo[$id]) { throw "Bad ledger on visit $visit for $id" }
    }
}
$containers = $distribution.Values | ForEach-Object { $_ } | Sort-Object -Unique
"Two visits, $($physical.Count) goods reconciled. Observed containers: $($containers -join ', ')"
