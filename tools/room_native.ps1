#Requires -Version 7.2
# HH-10 / HH-11 / HH-12 / HH-15 / HH-17 / HH-18 / HH-19. Run each mode in a fresh pwsh process. Only the base game's
# server assembly is used. No network, campaign, DLC activation or saved settings.
param(
    [Parameter(Mandatory)][string]$Game,
    [Parameter(Mandatory)][string]$Tsm,
    [switch]$Depot,
    [switch]$JoinNeighbors
)
$ErrorActionPreference = 'Stop'
$Game = (Resolve-Path -LiteralPath $Game).Path
$Tsm = (Resolve-Path -LiteralPath $Tsm).Path
$pack = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../package')).Path
$null = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'XNATypes.dll'))
$physics = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'Farseer.NetStandard.dll'))
$base = [Reflection.Assembly]::LoadFrom((Join-Path $Game 'DedicatedServer.dll'))
$instance = [Reflection.BindingFlags]'Public,NonPublic,Instance'
$static = [Reflection.BindingFlags]'Public,NonPublic,Static'
function Get-RoomTestType([string]$Name) { $base.GetType("Barotrauma.$Name", $true) }

$infoType = Get-RoomTestType 'SubmarineInfo'
$facilities = Get-Content -Raw -Encoding UTF8 (Join-Path $pack '../data/facilities.json') | ConvertFrom-Json -AsHashtable
$module = if ($Depot) { 'depot' } else { 'manufacturing' }
$path = Join-Path $pack $facilities.modules[$module].file
$infoCtor = $infoType.GetConstructors($instance).Where({ $_.GetParameters().Length -eq 5 })[0]
$info = $infoCtor.Invoke(@([string]$path, $null, $null, $true, $false))
if ($info.IsFileCorrupted -or !$info.IsOutpostModule -or $info.OutpostModuleInfo.MaxCount -ne $facilities.modules[$module].limit) {
    throw 'Invalid outpost module'
}
$neighbor = $info
if ($Depot -and $JoinNeighbors) {
    $other = Join-Path $pack $facilities.modules.manufacturing.file
    $neighbor = $infoCtor.Invoke(@([string]$other, $null, $null, $true, $false))
}
$worldType = $physics.GetType('FarseerPhysics.Dynamics.World', $true)
(Get-RoomTestType 'GameMain').GetProperty('World', $static).SetValue($null, [Activator]::CreateInstance($worldType))
$contentCtor = (Get-RoomTestType 'ContentXElement').GetConstructors($instance)[0]
$pathType = Get-RoomTestType 'ContentPath'

# Provide the server's connection labels and status effects in this process only.
$configField = (Get-RoomTestType 'GameSettings').GetField('currentConfig', $static)
$config = $configField.GetValue($null)
$config.Language = (Get-RoomTestType 'TextManager')::DefaultLanguage
$configField.SetValue($null, $config)
$approval = Get-Content -Raw -Encoding UTF8 (Join-Path $pack '../data/approved.json') | ConvertFrom-Json -AsHashtable
$swaps = [Xml.Linq.XElement]::Load((Join-Path $pack 'Map/SwappableInfos.xml'))
$allInserts = @($swaps.Elements() | ForEach-Object { $_.Attribute('SwappableItem').Value })
$inserts = @($allInserts | Where-Object { $_ -like 'tsmhh_*_insert' })
$depotInserts = @($allInserts | Where-Object { $_ -like 'tsmhh_depot_*' })
$production = Get-Content -Raw -Encoding UTF8 (Join-Path $pack '../data/production_index.json') | ConvertFrom-Json -AsHashtable
$parts = @($production.recipes.Keys | Where-Object { $production.recipes[$_].kind -eq 'part' })
if ($depotInserts.Count -ne 2 -or $allInserts.Count -ne 2 + $inserts.Count -or
    $production.schema -ne 1 -or !$parts.Count -or $inserts.Count -ne $production.lines.Count) {
    throw 'Room and production index do not agree'
}
$accepted = @($approval.products.Keys) + $parts + 'tsmhh_supplylot'
$cargo = $accepted + @($approval.parents.Keys)
$skipped = 0
foreach ($source in @(
    @{ Type='CorePackage'; File=(Join-Path $Game 'Content/ContentPackages/Vanilla.xml'); Root=$Game },
    @{ Type='RegularPackage'; File=(Join-Path $Tsm 'filelist.xml'); Root=$Tsm },
    @{ Type='RegularPackage'; File=(Join-Path $pack 'filelist.xml'); Root=$pack }
)) {
    $manifest = [Xml.Linq.XDocument]::Load($source.File)
    if ($source.Root -eq $Tsm -and $manifest.Root.Attribute('modversion').Value -ne $approval.tsm) {
        throw 'Wrong audited TSM version'
    }
    $package = (Get-RoomTestType $source.Type).GetConstructors($instance)[0].Invoke(@($manifest, [string]$source.File))
    if ($source.Type -eq 'CorePackage') {
        foreach ($tag in 'Text','Afflictions') {
            foreach ($reg in $manifest.Descendants($tag)) {
                $file = $reg.Attribute('file').Value
                if ($file -notin 'Content/Texts/English/EnglishVanilla.xml','Content/Afflictions.xml') { continue }
                $nativePath = $pathType::FromRaw($package, (Join-Path $Game $file))
                $type = Get-RoomTestType ($tag + 'File')
                $type.GetConstructors($instance)[0].Invoke(@($package, $nativePath)).LoadFile()
            }
        }
    }
    foreach ($tag in 'Structure','Item') {
        $prefabType = Get-RoomTestType ($tag + 'Prefab')
        $prefabCtor = $prefabType.GetConstructors($instance)[0]
        $fileCtor = (Get-RoomTestType ($tag + 'File')).GetConstructors($instance)[0]
        $wanted = @($info.SubmarineElement.Elements($tag) | ForEach-Object { $_.Attribute('identifier').Value })
        if ($Depot -and $JoinNeighbors) {
            $wanted += @($neighbor.SubmarineElement.Elements($tag) | ForEach-Object { $_.Attribute('identifier').Value })
        }
        if ($JoinNeighbors -and $tag -eq 'Item') { $wanted += 'bluewire' }
        if (!$JoinNeighbors -and $tag -eq 'Item') { $wanted += $allInserts + $cargo }
        foreach ($reg in $manifest.Descendants($tag)) {
            $file = $reg.Attribute('file').Value
            if (!$file) { continue }
            if ($file.StartsWith('%ModDir%/')) { $file = Join-Path $source.Root $file.Substring(9) }
            else { $file = Join-Path $Game $file }
            $nativeFile = $fileCtor.Invoke(@($package, $pathType::FromRaw($package, $file)))
            foreach ($entry in ([Xml.Linq.XElement]::Load($file)).Elements()) {
                $key = $entry.Attribute('identifier').Value ?? $entry.Name.LocalName
                if ($key -notin $wanted) { continue }
                # Only transient definitions change. Test native storage without
                # unrelated recipe ingredients or the DLC workstation code.
                # check_install.py and native.ps1 check the unmodified originals.
                if ($key -in $cargo) {
                    foreach ($recipe in @($entry.Elements('Fabricate'))) { $recipe.Remove() }
                }
                if ($source.Root -eq $pack) {
                    foreach ($component in @($entry.Elements('WorkstationComponent'))) {
                        $component.Remove()
                        $skipped++
                    }
                }
                $xml = $contentCtor.Invoke(@($package, $entry.psobject.BaseObject))
                $prefabType::Prefabs.Add($prefabCtor.Invoke(@($xml, $nativeFile)), $false)
            }
        }
    }
}
$expectedSkipped = if ($Depot) { 1 } else { 2 }
if ($Depot -and $JoinNeighbors) { $expectedSkipped += 2 }
if (!$JoinNeighbors) { $expectedSkipped += $allInserts.Count }
if ($skipped -ne $expectedSkipped) { throw 'Review isolated workstation fixture' }

$subType = Get-RoomTestType 'Submarine'
$outpost = Get-RoomTestType 'OutpostGenerator'
$gapType = Get-RoomTestType 'OutpostModuleInfo+GapPosition'
if ($JoinNeighbors) {
    # Two temporary copies exercise both joins at once. The fixture bypasses
    # module selection and purchasing, including the single-room limit.
    $placedCtor = (Get-RoomTestType 'PlacedModule').GetConstructors($instance).Where({ $_.GetParameters().Length -eq 4 })[0]
    $ctor = $subType.GetConstructors($instance)[0]
    $delegateType = $ctor.GetParameters()[2].ParameterType
    $settings = [Xml.Linq.XElement]::Parse('<OutpostGenerationParams identifier="tsmhh_test" AlwaysGenerateHallways="false" />')
    $xml = $contentCtor.Invoke(@($null, $settings))
    $options = (Get-RoomTestType 'OutpostGenerationParams').GetConstructors($instance)[0].Invoke(@($xml, $null))
    $loader = {
        param($ship)
        $idOffset = [int]$ship.IdOffset
        $all = [Activator]::CreateInstance($delegateType.GetGenericArguments()[1])
        $parent = $null
        foreach ($side in 'None','Right','Left') {
            $index = $ship.OutpostModules.Count
            $layout = if ($index) { $neighbor } else { $info }
            $part = $placedCtor.Invoke(@($index, $layout, $parent, [Enum]::Parse($gapType, $side)))
            $ship.OutpostModules.Add($part)
            $arguments = @($ship, $part, $index, $options, $idOffset, $null, $null)
            $null = $outpost.GetMethod('LoadModule', $static).Invoke($null, $arguments)
            $idOffset = $arguments[4]
            $all.AddRange($part.Entities)
            if (!$parent) { $parent = $part }
        }
        foreach ($part in $ship.OutpostModules) {
            $move = $part.Offset + $ship.HiddenSubPosition
            $null = $subType.GetMethod('RepositionEntities', $static).Invoke($null, @($move, $part.Entities))
        }
        (Get-RoomTestType 'Gap')::UpdateHulls()
        $hallways = $outpost.GetMethod('GenerateHallways', $static).Invoke($null, @(
            $ship, $null, $ship.OutpostModules, [Array]::CreateInstance($infoType, 0)
        ))
        $all.AddRange($hallways)
        return ,$all
    } -as $delegateType
    $sub = $ctor.Invoke(@($info, $false, $loader, $null))
    $center = $sub.OutpostModules[0].Entities
    foreach ($index in 1,2) {
        $part = $sub.OutpostModules[$index]
        $mustHave = 'tsmhh_room_receiving'
        if (@($part.Entities | Where-Object { $_.Prefab.Identifier -eq $mustHave }).Count -ne 1) {
            throw 'Missing manufacturing neighbor'
        }
        if ($part.Offset.X -ne (2 * $index - 3) * 1089 -or $part.Offset.Y -ne 0 -or
            $part.ThisGap.linkedTo.Count -ne 2 -or $part.PreviousGap.linkedTo.Count -ne 2 -or
            $part.HallwayEntities.Count -ne 8) { throw "Failed neighbor join $index" }
    }
    Write-Output 'Native joins at -1089/+1089, 8 inter-module links per side'
} else {
    $sub = $subType::Load($info, $false, $null)
    $center = (Get-RoomTestType 'MapEntity')::MapEntityList
    foreach ($side in 'Left','Right') {
        $expected = [Enum]::Parse($gapType, $side)
        $gap = $outpost.GetMethod('GetGap', $static).Invoke($null, @($center, $expected))
        if (!$gap.ConnectedDoor.UseBetweenOutpostModules -or
            $outpost.GetMethod('GetGapPosition', $static).Invoke($null, (, $gap)) -ne $expected) {
            throw "Missing usable $side interface"
        }
    }
}
foreach ($tag in 'Structure','Item','WayPoint','Gap','Hull') {
    $loaded = @($center | Where-Object { $_.GetType().Name -eq $tag })
    $expected = @($info.SubmarineElement.Elements($tag))
    if ($loaded.Count -ne $expected.Count) { throw "Dropped or duplicated $tag while loading module" }
    if ($tag -eq 'Item') {
        $keys = $expected | ForEach-Object { $_.Attribute('identifier').Value }
        $actual = $loaded | ForEach-Object { [string]$_.Prefab.Identifier }
        if (Compare-Object $keys $actual) { throw 'Wrong native item identifiers' }
    }
}
Write-Output "Base server: $module, $(@($info.SubmarineElement.Elements('Item')).Count) items, 2 interfaces. DLC workstations excluded."

$pathType = Get-RoomTestType 'PathFinder'
$finder = $pathType.GetConstructors($instance)[0].Invoke(@((Get-RoomTestType 'WayPoint')::WayPointList, $true))
$nodes = @($pathType.GetField('nodes', $instance).GetValue($finder) | Sort-Object { $_.Waypoint.Position.X })
$count = if ($JoinNeighbors) { 34 } else { 12 }
if ($nodes.Count -ne $count) { throw 'Unexpected number of active path nodes' }
$find = $pathType.GetMethods($instance).Where({ $_.Name -eq 'FindPath' -and $_.GetParameters().Length -eq 6 })[0]
foreach ($start in 0,($count-1)) {
    $route = $find.Invoke($finder, @(
        $nodes[$start].psobject.BaseObject, $nodes[$count-1-$start].psobject.BaseObject,
        $null, 'room test', [float]0, [float]0
    ))
    if ($route.Unreachable -or $route.HasOutdoorsNodes -or $route.Nodes.Count -ne $count) {
        throw 'No complete indoor path between doors'
    }
}
Write-Output "PathFinder: both directions, $count indoor nodes"

$powered = Get-RoomTestType 'Items.Components.Powered'
$hull = $center | Where-Object { $_.GetType().Name -eq 'Hull' }
$components = $powered::PoweredList | Where-Object { $_.Item.CurrentHull -eq $hull }
$battery = $components | Where-Object { $_.GetType().Name -eq 'PowerContainer' }
$fabricator = $components | Where-Object { $_.Item.Prefab.Identifier -eq 'tsm_fabricator' }
$pump = $components | Where-Object { $_.GetType().Name -eq 'Pump' }
$oxygen = $components | Where-Object { $_.GetType().Name -eq 'OxygenGenerator' }
$vent = $oxygen.Item.linkedTo.Components | Where-Object { $_.GetType().Name -eq 'Vent' }
if (!$vent -or !$pump.IsOn -or !$oxygen.IsActive -or $battery.Charge -ne 2000) { throw 'Missing utilities' }
if ($JoinNeighbors) { $battery.Charge = 0 }
if ($Depot) {
    if ($fabricator) { throw 'Unexpected depot fabricator' }
} else { $fabricator.IsActive = $true }
$powered::UpdateGrids($true)
$dt = [float](1/60)
for ($i=0; $i -lt 600; $i++) { $powered::UpdatePower($dt) }
$grids = @($powered::Grids.Values)
$expectedLoad = if ($JoinNeighbors) { 1415 } else { 805 }
if ($Depot) { $expectedLoad -= 500 }
if ($grids.Count -ne 1 -or $grids[0].Load -ne $expectedLoad -or $grids[0].Power -ne $expectedLoad -or
    $grids[0].Voltage -ne 1 -or (!$Depot -and $fabricator.CurrPowerConsumption -ne 500)) { throw 'Unexpected power balance' }
if ($JoinNeighbors) {
    $sources = @($powered::PoweredList | Where-Object { $_.GetType().Name -eq 'PowerContainer' -and $_ -ne $battery })
    if ($battery.Charge -ne 0 -or $sources.Count -ne 2 -or @($sources.Where({ $_.CurrPowerOutput -ne $expectedLoad / 2 })).Count) {
        throw 'Expected power from two neighbors with central battery empty'
    }
} elseif ($battery.Charge -ge 2000 -or $battery.CurrPowerOutput -ne $expectedLoad) { throw 'Isolated battery disconnected' }
Write-Output "600 grid updates: load and supply $expectedLoad, voltage 1, center charge $($battery.Charge)"

# Exercise the components against a partially flooded, oxygen-depleted hull.
$hull.WaterVolume = 5000
$hull.Oxygen = 10000
for ($i=0; $i -lt 60; $i++) {
    $powered::UpdatePower($dt)
    $oxygen.Update($dt, $null)
    $vent.Update($dt, $null)
    $pump.Update($dt, $null)
}
if ($hull.WaterVolume -ne 0 -or $hull.Oxygen -le 10000) { throw 'Failed utility step' }
Write-Output "60 utility updates: water 5000 to 0, oxygen 10000 to $($hull.Oxygen)"
if (!$JoinNeighbors) {
    $prefabs = @{}
    foreach ($prefab in (Get-RoomTestType 'ItemPrefab')::Prefabs) { $prefabs[[string]$prefab.Identifier] = $prefab }
    $makeItem = (Get-RoomTestType 'Item').GetConstructors($instance).Where({
        $_.GetParameters()[0].ParameterType.Name -eq 'ItemPrefab'
    })[0]
}
if (!$JoinNeighbors -and !$Depot) {
    $cabinet = $center | Where-Object { $_.Prefab.Identifier -eq 'tsmhh_room_receiving' }
    $storage = $cabinet.Components | Where-Object { $_.GetType().Name -eq 'ItemContainer' }
    foreach ($key in $accepted) {
        if (!$prefabs[$key] -or !$storage.CanBeContained($prefabs[$key])) { throw "Rejected product $key" }
    }
    if ($storage.Capacity -ne 20 -or $storage.CanBeContained($prefabs['extinguisher'])) {
        throw 'Incorrect cabinet filter or size'
    }
    Write-Output "Cabinet accepts $($approval.products.Count) products, $($parts.Count) components and supply lots and rejects control. Fabricate excluded."
    # Prefer ordinary accessories, but tolerate changes to the approved roster.
    $sampleKeys = @('tsm_sight_c79','tsm_flashlight') + @($approval.products.Keys)
    $sampleKey = $sampleKeys | Where-Object { $approval.products.Contains($_) } | Select-Object -First 1
    $extraKey = $sampleKeys | Where-Object { $_ -ne $sampleKey -and $approval.products.Contains($_) } | Select-Object -First 1
    $samples = @('tsmhh_supplylot',$sampleKey) + $parts
    if (!$extraKey -or $samples.Count -gt $storage.Capacity) { throw 'Invalid sample set' }
    for ($index = 0; $index -lt $samples.Count; $index++) {
        $item = $makeItem.Invoke(@($prefabs[$samples[$index]], $cabinet.Position, $sub, [uint16]0, $true))
        if (!$storage.Inventory.TryPutItem($item, $index, $false, $false, $null, $false, $false, $false, $false, $false)) {
            throw 'Failed to place sample'
        }
    }
    $slot = $center | Where-Object { $_.Prefab.Identifier -eq 'tsmhh_room_slot' }
    foreach ($id in $depotInserts) {
        if ($slot.CanBeSwappedTo($prefabs[$id],$null)) { throw "Depot upgrade crossed families: $id" }
    }
    $origin = $slot.Rect
    $offset = $slot.Position - $hull.Position
    # Install, replace directly, uninstall. Exercise every mapping twice.
    # The declared uninstall target is replaced directly, bypassing purchase UI.
    for ($i=0; $i -lt $inserts.Count; $i++) {
        foreach ($key in $inserts[$i],$inserts[($i+1)%$inserts.Count],'tsmhh_room_slot') {
            if ($key -eq 'tsmhh_room_slot') {
                if ([string]$slot.Prefab.SwappableItem.ReplacementOnUninstall -ne $key) { throw 'Missing return slot' }
            } elseif (!$slot.CanBeSwappedTo($prefabs[$key], $null)) { throw "Cannot install $key" }
            $slot.ReplaceWithLinkedItems($prefabs[$key])
            $bay = @($center | Where-Object { $_.Prefab.SwappableItem.SwapIdentifier -eq 'tsmhh_room_swap' })
            if (!$slot.Removed -or $bay.Count -ne 1 -or [string]$bay[0].Prefab.Identifier -ne $key -or
                $bay[0].Rect -ne $origin -or $bay[0].CurrentHull -ne $hull) { throw "Slot drift or duplicate $key" }
            $slot = $bay[0]
            for ($index = 0; $index -lt $samples.Count; $index++) {
                if ([string]$storage.Inventory.GetItemAt($index).Prefab.Identifier -ne $samples[$index]) {
                    throw 'Changed cabinet stock during swap'
                }
            }
        }
    }
    Write-Output "$($inserts.Count) install / replace / return cycles: no drift, stock retained"
    $slot.ReplaceWithLinkedItems($prefabs[$inserts[0]])
    $saved = [Xml.Linq.XElement]::Parse('<Submarine/>')
    $sub.SaveToXElement($saved)
    $copy = $infoCtor.Invoke(@([string]$path, $null, $saved, $true, $false))
    $clone = $subType::Load($copy, $false, $null)
    $loaded = $center | Where-Object { $_.Submarine -eq $clone }
    $restored = $loaded | Where-Object { $_.Prefab.Identifier -eq 'tsmhh_room_receiving' }
    $station = $loaded | Where-Object { [string]$_.Prefab.Identifier -eq $inserts[0] }
    if (!$station -or ($station.Position - $station.CurrentHull.Position) -ne $offset -or
        @($restored.ContainedItems).Count -ne $samples.Count) { throw 'Room state lost on in-memory reload' }
    for ($index = 0; $index -lt $samples.Count; $index++) {
        $sample = $restored.OwnInventory.GetItemAt($index)
        if ([string]$sample.Prefab.Identifier -ne $samples[$index]) { throw 'Missing restored sample' }
        $restored.OwnInventory.RemoveItem($sample)
        if ($restored.OwnInventory.Contains($sample)) { throw 'Failed to retrieve sample' }
    }
    if (@($restored.ContainedItems).Count -ne 0) { throw 'Unexpected remaining samples' }
    Write-Output "In-memory submarine XML: mounted station retained, $($samples.Count) cabinet samples restored and retrieved"

    # Retain the historical 16 + 4 stack stress case independently of how
    # the current recipes distribute their cost among intermediate materials.
    $inventory = $restored.OwnInventory
    $batch = 20
    $limit = [int]$prefabs['tsmhh_supplylot'].MaxStackSize
    if ($limit -ne 16) { throw "Review batch versus stack size: $batch / $limit" }
    for ($i=0; $i -lt ($batch + 18); $i++) {
        $isLot = $i -lt $batch
        $index = if ($isLot) { [int][Math]::Floor($i / $limit) } else { $i - $batch + 2 }
        $key = if ($isLot) { 'tsmhh_supplylot' } else { $sampleKey }
        $item = $makeItem.Invoke(@($prefabs[$key], $restored.Position, $clone, [uint16]0, $true))
        if (!$inventory.TryPutItem($item, $index, $false, $true, $null, $false, $false, $false, $false, $false)) {
            throw "Failed stack placement at $index, item $i"
        }
    }
    $extra = $makeItem.Invoke(@($prefabs[$extraKey], $restored.Position, $clone, [uint16]0, $true))
    if ($inventory.CanBePut($extra) -or
        $inventory.TryPutItem($extra, 19, $false, $false, $null, $false, $false, $false, $false, $false) -or
        $inventory.Contains($extra) -or @($restored.ContainedItems).Count -ne 38) {
        throw 'Full cabinet accepted an incompatible stack or lost an existing item'
    }
    # HH-09 / HH-12. Retry the same refused item after clearing exactly one
    # slot. Check its identity again after loading the room XML.
    $last = $storage.Capacity - 1
    $removed = $inventory.GetItemAt($last)
    $inventory.RemoveItem($removed)
    if (!$inventory.CanBePut($extra) -or
        !$inventory.TryPutItem($extra, $last, $false, $false, $null, $false, $false, $false, $false, $false) -or
        $inventory.GetItemAt($last) -ne $extra -or $inventory.Contains($removed) -or
        @($restored.ContainedItems).Count -ne 38) { throw 'Refused item could not use a vacated slot' }
    $removed.Remove()
    $snapshot = [Xml.Linq.XElement]::Parse('<Submarine/>')
    $clone.SaveToXElement($snapshot)
    $second = $subType::Load($infoCtor.Invoke(@([string]$path, $null, $snapshot, $true, $false)), $false, $null)
    $copyCabinet = $center | Where-Object {
        $_.Submarine -eq $second -and $_.Prefab.Identifier -eq 'tsmhh_room_receiving'
    }
    $lotItems = @($copyCabinet.ContainedItems | Where-Object { $_.Prefab.Identifier -eq 'tsmhh_supplylot' })
    if ($lotItems.Count -ne 20 -or @($copyCabinet.ContainedItems).Count -ne 38 -or
        @($copyCabinet.OwnInventory.GetItemsAt(0)).Count -ne 16 -or
        @($copyCabinet.OwnInventory.GetItemsAt(1)).Count -ne 4) { throw 'Stack loss on reload' }
    for ($index = 2; $index -le $last; $index++) {
        $expected = if ($index -eq $last) { $extraKey } else { $sampleKey }
        if ([string]$copyCabinet.OwnInventory.GetItemAt($index).Prefab.Identifier -ne $expected) {
            throw "Unexpected full cabinet contents at $index after reload"
        }
    }
    foreach ($lotItem in $lotItems) { $copyCabinet.OwnInventory.RemoveItem($lotItem) }
    if (@($copyCabinet.ContainedItems).Count -ne 18 -or @($restored.ContainedItems).Count -ne 38 -or
        @($cabinet.ContainedItems).Count -ne $samples.Count) { throw 'Cabinet state leaked between independent loads' }
    Write-Output 'Full cabinet: 16 + 4 lots and 18 items saved, overflow refused then retried, three loads isolated'
}
# HH-18 / HH-19. Exercise the native item filters, then hold real samples
# in all three cabinets while changing the two stations independently.
if (!$JoinNeighbors -and $Depot) {
    $assignments = @{ tsmhh_supplylot = 'parts' }
    foreach ($line in $production.lines) {
        foreach ($key in $line.products.Keys) {
            $spec = $production.recipes[$key]
            $group = if ($spec.kind -eq 'part') { 'parts' }
                elseif ($line.category -in 'ammunition','specialty' -or $line.key -in 'naval','grenades' -or
                    $spec.amount -gt 1) { 'ammo' } else { 'gear' }
            $assignments.Add($key,$group)
        }
    }
    $fixtures = @{parts='tsmhh_charge'; ammo='tsm_12_ld'; gear='tsm_sight_c79'}
    $cabinets = @{}
    foreach ($group in $fixtures.Keys) {
        $box = @($center | Where-Object { $_.Prefab.Identifier -eq "tsmhh_depot_$group" })
        if ($box.Count -ne 1 -or $box[0].CurrentHull -ne $hull) { throw "Missing cabinet: $group" }
        $cabinets[$group] = $box[0]
        $storage = $box[0].Components | Where-Object { $_.GetType().Name -eq 'ItemContainer' }
        if ($storage.Capacity -ne 20 -or $storage.CanBeContained($prefabs['extinguisher'])) {
            throw "Wrong capacity or open filter: $group"
        }
        $passed = 0
        foreach ($key in $accepted) {
            if (!$assignments[$key] -or !$prefabs[$key] -or
                $storage.CanBeContained($prefabs[$key]) -ne ($assignments[$key] -eq $group)) {
                throw "Wrong cabinet filter: $group / $key"
            }
            if ($assignments[$key] -eq $group) { $passed++ }
        }
        Write-Output "Depot $group cabinet: $passed of $($accepted.Count) accepted"
    }
    foreach ($group in $fixtures.Keys) {
        $box = $cabinets[$group]
        foreach ($index in 0..19) {
            $item = $makeItem.Invoke(@($prefabs[$fixtures[$group]],$box.Position,$sub,[uint16]0,$true))
            foreach ($other in $fixtures.Keys) {
                if ($other -ne $group -and $cabinets[$other].OwnInventory.CanBePut($item)) {
                    throw "Cross-cabinet item accepted: $group / $other"
                }
            }
            if (!$box.OwnInventory.TryPutItem($item,$index,$false,$false,$null,$false,$false,$false,$false,$false)) {
                throw "Cannot store $group sample at $index"
            }
        }
    }
    function Get-DepotBays($ship) {
        $center | Where-Object {
            $_.Submarine -eq $ship -and $_.Prefab.SwappableItem.SwapIdentifier -eq 'tsmhh_depot_swap'
        } | Sort-Object { $_.Position.X }
    }
    $empty = 'tsmhh_depot_slot'
    $left,$right = $depotInserts
    $bays = @(Get-DepotBays $sub)
    if ($bays.Count -ne 2 -or ($bays.Prefab.Identifier -join ',') -ne "$empty,$empty") { throw 'Expected two bays' }
    $origin = $bays.Rect
    $offsets = @($bays | ForEach-Object { $_.Position - $hull.Position })
    foreach ($bay in $bays) {
        foreach ($id in $inserts) {
            if ($bay.CanBeSwappedTo($prefabs[$id],$null)) { throw "Manufacturing upgrade crossed families: $id" }
        }
    }
    # Exercise both equal-pair configurations, both mixed pairs and removals.
    $changes = @(@(0,$left),@(1,$left),@(0,$right),@(1,$right),@(0,$empty),@(1,$empty),@(0,$left),@(1,$right))
    foreach ($change in $changes) {
        $index,$key = $change
        $slot = $bays[$index]
        $peer = $bays[1 - $index]
        if ($key -eq $empty) {
            if ([string]$slot.Prefab.SwappableItem.ReplacementOnUninstall -ne $key) { throw 'Invalid return slot' }
        } elseif (!$slot.CanBeSwappedTo($prefabs[$key],$null)) { throw "Cannot install $key" }
        $slot.ReplaceWithLinkedItems($prefabs[$key])
        $bays = @(Get-DepotBays $sub)
        if ($bays.Count -ne 2 -or !$slot.Removed -or $bays[1 - $index] -ne $peer -or $peer.Removed -or
            [string]$bays[$index].Prefab.Identifier -ne $key -or $bays[$index].Rect -ne $origin[$index] -or
            $bays[$index].CurrentHull -ne $hull) { throw "Slot drift or peer replacement: $index / $key" }
        foreach ($group in $fixtures.Keys) {
            if (@($cabinets[$group].ContainedItems).Count -ne 20 -or
                [string]$cabinets[$group].OwnInventory.GetItemAt(0).Prefab.Identifier -ne $fixtures[$group]) {
                throw "Changed $group inventory during swap"
            }
        }
    }
    $saved = [Xml.Linq.XElement]::Parse('<Submarine/>')
    $sub.SaveToXElement($saved)
    $clone = $subType::Load($infoCtor.Invoke(@([string]$path,$null,$saved,$true,$false)), $false, $null)
    $restored = @(Get-DepotBays $clone)
    if ($restored.Count -ne 2 -or ($restored.Prefab.Identifier -join ',') -ne "$left,$right") {
        throw 'Mounted depot stations lost on reload'
    }
    foreach ($index in 0,1) {
        $bay = $restored[$index]
        if (($bay.Position - $bay.CurrentHull.Position) -ne $offsets[$index]) { throw 'Bay moved on reload' }
    }
    foreach ($group in $fixtures.Keys) {
        $box = $center | Where-Object { $_.Submarine -eq $clone -and $_.Prefab.Identifier -eq "tsmhh_depot_$group" }
        foreach ($index in 0..19) {
            $item = $box.OwnInventory.GetItemAt($index)
            if ([string]$item.Prefab.Identifier -ne $fixtures[$group]) { throw "Lost $group sample at $index" }
            $box.OwnInventory.RemoveItem($item)
        }
        if (@($box.ContainedItems).Count -or @($cabinets[$group].ContainedItems).Count -ne 20) {
            throw "Inventory leaked between loads: $group"
        }
    }
    Write-Output "Depot: $($changes.Count) independent swaps, both stations and 60 occupied slots restored"
}
$messages = (Get-RoomTestType 'DebugConsole').GetField('queuedMessages', $static).GetValue($null)
if ($messages.Count) { throw "Review $($messages.Count) native diagnostic messages in isolation" }
Write-Output 'Native room fixture passed. No active campaign, DLC simulation, player or network.'
