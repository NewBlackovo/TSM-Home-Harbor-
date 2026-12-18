#Requires -Version 7.2
# HH-03, HH-08, HH-09, HH-12, HH-15, HH-16. Run the full native checks in a fresh process
# first and reuse their registered prefabs, parsed recipes and ore fixture.
# This runs ResourceGenerator.Tick, not the campaign world or a network server.
param(
    [Parameter(Mandatory)][string]$Game,
    [Parameter(Mandatory)][string]$Tsm,
    [Parameter(Mandatory)][ValidateSet('Client','Server')][string]$Target
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'native.ps1') -Game $Game -Tsm $Tsm -Target $Target

# A shell with only the resource manager populated. No map, location, NPCs or
# entity spawning. Explicitly supply the generator's activation state.
$siteType = $dlc.GetType('HomeAndHarbor.PersistentOutpostData',$true)
$site = [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($siteType)
$manager = $managerCtor.Invoke(@($null,$null,[Xml.Linq.XElement]::Parse('<Resources/>')))
$siteType.GetProperty('ResourceManager',$flags).SetValue($site,$manager)
$ledgers = $manager.GetType().GetField('ResourcesByIdentifier',$flags).GetValue($manager)
$generatorType = $dlc.GetType('HomeAndHarbor.ResourceGenerator',$true)
$generatorCtor = $generatorType.GetConstructors($flags)[0]
$active = $generatorType.GetProperty('IsActive',$flags)
$tick = $generatorType.GetMethod('Tick',$flags)
$shared = [Activator]::CreateInstance($tick.GetParameters()[1].ParameterType.GetElementType())
$enabled = [Enum]::Parse($dlc.GetType('HomeAndHarbor.ResourceGenerator+ConversionState',$true),'Enabled')
$definitions = @{}
foreach ($root in $items,$roomItems) {
    foreach ($node in $root.Descendants('ResourceGenerator')) {
        $definitions.Add($node.Parent.Parent.Attribute('identifier').Value,$node)
    }
}
function New-TestGenerator([string]$name, $owner = $manager) {
    $xml = $definitions[$name]
    return $generatorCtor.Invoke(@($xml.psobject.BaseObject,$null,$owner,$name))
}
function Invoke-ProductionStep($generator) {
    $shared.Clear()
    $null = $tick.Invoke($generator,@($site,$shared))
}
# The bulk project requires a complete 8+4 batch, and must not enable the
# single-lot switch. Start one plastic short, then supply exactly five batches.
$mine = $ctor.Invoke(@($oreResource.psobject.BaseObject,$manager,$null))
$stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
$ledgers[$prep.ResourceIdentifier] = $mine
$ledgers[$prep.OutputResource] = $stock
$locker = New-TestGenerator 'tsmhh_room_receiving'
$active.SetValue($locker,$true)
if (!$locker.SetConversionState($bulk.GetHash(),$enabled)) { throw 'Bulk switch failed' }
$mine.Modify($steel,[single]40)
$mine.Modify($plastic,[single]3)
Invoke-ProductionStep $locker
if ($stock.CountItems($lot) -or $mine.CountItems($steel) -ne 40 -or $mine.CountItems($plastic) -ne 3) {
    throw 'Partial bulk debit'
}
$mine.Modify($plastic,[single]17)
foreach ($batch in 1..5) {
    Invoke-ProductionStep $locker
    if ($stock.CountItems($lot) -ne 4*$batch -or $mine.CountItems($steel) -ne 40-8*$batch -or
        $mine.CountItems($plastic) -ne 20-4*$batch) { throw 'Bulk balance mismatch' }
}
$boxer = New-TestGenerator 'tsmhh_packingbench'
$crate = $catalogRecipes['tsm_metalcrate']
$box = $crate.ProducedItems[0].Item
$active.SetValue($boxer,$true)
if (!$boxer.SetConversionState($crate.GetHash(),$enabled)) { throw 'Crate switch failed' }
Invoke-ProductionStep $boxer
Invoke-ProductionStep $boxer
if ($stock.CountItems($lot) -ne 18 -or $stock.CountItems($box) -ne 1) { throw 'Crate debit or pause failed' }
$stock.Modify($box,[single]-1)
Invoke-ProductionStep $boxer
if ($stock.CountItems($lot) -ne 16 -or $stock.CountItems($box) -ne 1) { throw 'Crate restock failed' }
Write-Output "$Target bulk lots (5 x 4), empty crate debit, cap and restock OK"

# HH-08 / HH-09 / HH-12. Fund the actual chain on demand. Stage deeper
# components first, as they can consume shallower inputs of the same batch.
$lotId = 'tsmhh_supplylot'
$depths = @{ $lotId = 0 }
$inputOrder = @{}
function Get-ProductionDepth([string]$id) {
    if ($depths.ContainsKey($id)) {
        if ($depths[$id] -lt 0) { throw "Production cycle at $id" }
        return $depths[$id]
    }
    if (!$projects.Contains($id)) { throw "Missing supplier: $id" }
    $depths[$id] = -1
    $depth = 0
    foreach ($key in $projects[$id].inputs.Keys) {
        $depth = [Math]::Max($depth, [int](Get-ProductionDepth $key))
    }
    $inputOrder[$id] = @($projects[$id].inputs.Keys | Sort-Object { $depths[$_] } -Descending)
    $depths[$id] = $depth + 1
    return $depth + 1
}
foreach ($key in $projects.Keys) { $null = Get-ProductionDepth $key }

# One independent switch state per project and route in the isolated fixture.
function Get-ProductionMachine([string]$id, [bool]$bay) {
    $name = if ($id -eq $lotId) {
        if ($bay) { 'tsmhh_room_receiving' } else { 'tsmhh_packingbench' }
    } else {
        $suffix = if ($bay) { '_insert' } else { '_bench' }
        'tsmhh_' + $projects[$id].line + $suffix
    }
    $key = "$name/$id"
    if (!$machines.ContainsKey($key)) {
        $machine = New-TestGenerator $name
        $recipe = $catalogRecipes[$id]
        # Exercise both inactive states with enough material to make a batch.
        $active.SetValue($machine,$true)
        Assert-StationIdle $machine $recipe
        $active.SetValue($machine,$false)
        if (!$machine.SetConversionState($recipe.GetHash(),$enabled)) { throw "Switch failed: $key" }
        Assert-StationIdle $machine $recipe
        $active.SetValue($machine,$true)
        $machines[$key] = $machine
    }
    return $machines[$key]
}
function Assert-StationIdle($machine, $recipe) {
    $source = $ledgers[$recipe.ResourceIdentifier]
    $target = $recipe.ProducedItems[0].Item
    $before = $stock.CountItems($target)
    $balances = foreach ($ingredient in $recipe.ConsumedItems) { $source.CountItems($ingredient.Item) }
    Invoke-ProductionStep $machine
    if ($stock.CountItems($target) -ne $before) { throw "Unexpected production: $target" }
    for ($i = 0; $i -lt $recipe.ConsumedItems.Length; $i++) {
        if ($source.CountItems($recipe.ConsumedItems[$i].Item) -ne $balances[$i]) { throw "Unexpected debit: $target" }
    }
}
function Request-Ingredients([string]$id, [bool]$bay) {
    if ($id -eq $lotId) {
        $mine.Modify($steel,[single]2)
        $mine.Modify($plastic,[single]1)
        $totals.lots++
        return
    }
    foreach ($key in $inputOrder[$id]) {
        $component = $catalogRecipes[$key].ProducedItems[0].Item
        while ($stock.CountItems($component) -lt $projects[$id].inputs[$key]) {
            $before = $stock.CountItems($component)
            Invoke-ProjectBatch $key $bay
            if ($stock.CountItems($component) -le $before) { throw "Blocked component: $key at $id" }
        }
    }
}
function Invoke-ProjectBatch([string]$id, [bool]$bay, [switch]$Probe) {
    Request-Ingredients $id $bay
    $recipe = $catalogRecipes[$id]
    $source = $ledgers[$recipe.ResourceIdentifier]
    $machine = Get-ProductionMachine $id $bay
    $target = $recipe.ProducedItems[0]
    $expected = $stock.CountItems($target.Item) + $target.Amount
    if ($id -ne $lotId -and $expected -gt $projects[$id].cap) { throw "Unreachable supply target: $id" }
    $remaining = @{}
    foreach ($ingredient in $recipe.ConsumedItems) {
        $surplus = $source.CountItems($ingredient.Item) - $ingredient.Amount
        if ($surplus -lt 0) { throw "Unfunded ingredient at $id" }
        $remaining[$ingredient.Item] = $surplus
        if ($Probe) {
            # Temporarily remove this ingredient down to batch size minus one.
            $source.Modify($ingredient.Item,[single](-1 - $surplus))
            Assert-StationIdle $machine $recipe
            $source.Modify($ingredient.Item,[single](1 + $surplus))
            $totals.shortages++
        }
    }
    Invoke-ProductionStep $machine
    if ($stock.CountItems($target.Item) -ne $expected) { throw "Wrong batch yield: $id" }
    foreach ($ingredient in $recipe.ConsumedItems) {
        if ($source.CountItems($ingredient.Item) -ne $remaining[$ingredient.Item]) {
            throw "Wrong batch debit: $id / $($ingredient.Item)"
        }
    }
}
# A machine retains only its own switch. Each product starts with a fresh
# pair of ledgers in the same manager. Reuse parsed generators across runs.
$machines = @{}
$totals = @{ shortages = 0; tested = 0; lots = 0 }
foreach ($id in $projects.Keys) {
    $mine = $ctor.Invoke(@($oreResource.psobject.BaseObject,$manager,$null))
    $stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
    $ledgers[$prep.ResourceIdentifier] = $mine
    $ledgers[$prep.OutputResource] = $stock
    $plan = $projects[$id]
    $recipe = $catalogRecipes[$id]
    $product = $recipe.ProducedItems[0].Item
    $full = $plan.cap - ($plan.cap % $plan.amount)
    $totals.lots = 0
    Invoke-ProjectBatch $id $false -Probe
    for ($i = $plan.amount; $i -lt $full; $i += $plan.amount) { Invoke-ProjectBatch $id $false }
    if ($stock.CountItems($product) -ne $full) { throw "Missing stock: $id" }

    # Fully fund the room route before testing the shared stock ceiling.
    Request-Ingredients $id $true
    $insert = Get-ProductionMachine $id $true
    Assert-StationIdle $insert $recipe
    $stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$stock.Save()))
    $ledgers[$prep.OutputResource] = $stock
    Assert-StationIdle $insert $recipe
    $stock.Modify($product,[single](-$plan.amount))
    Invoke-ProjectBatch $id $true -Probe
    if ($stock.CountItems($product) -ne $full -or $mine.CountItems($steel) -or $mine.CountItems($plastic)) {
        throw "Failed restock: $id"
    }
    # The full store, the withdrawn batch and any surplus components must
    # account for every lot packed since this chain started.
    $accounted = $stock.CountItems($lot) + ($full + $plan.amount) * $plan.lots
    foreach ($key in $parts.Keys) {
        if ($key -ne $id) {
            $accounted += $stock.CountItems($catalogRecipes[$key].ProducedItems[0].Item) * $parts[$key].lots
        }
    }
    if ($accounted -ne $totals.lots) { throw "Lot budget mismatch: $id" }
    $totals.tested++
}
if ($totals.tested -ne $products.Count + $parts.Count) { throw 'Incomplete production coverage' }
Write-Output "$Target $($products.Count) products and $($parts.Count) parts: ore to full stock, reload, withdrawal and bay refill"
Write-Output "$Target $($totals.shortages) isolated single-input shortage ticks passed"

# HH-16. Competing switches on the same machine. Fund two distinct projects once,
# then run a single update. Only one can debit. Refill that project's inputs
# and fill its stock to capacity to force the next update to choose its peer.
$throttle = 0
foreach ($line in $lines) {
    if ($line.products.Count -lt 2) { continue }
    $pair = @($line.products.Keys)[0,1]
    $funds = @{}
    foreach ($key in $pair) {
        foreach ($part in $catalogRecipes[$key].ConsumedItems) {
            $funds[$part.Item] += [int]$part.Amount
        }
    }
    foreach ($suffix in '_bench','_insert') {
        $stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
        $ledgers[$prep.OutputResource] = $stock
        foreach ($part in $funds.Keys) { $stock.Modify($part,[single]$funds[$part]) }
        $name = 'tsmhh_' + $line.key + $suffix
        $machine = New-TestGenerator $name
        foreach ($key in $pair) {
            if (!$machine.SetConversionState($catalogRecipes[$key].GetHash(),$enabled)) {
                throw "Cannot enable two projects: $name"
            }
        }
        $active.SetValue($machine,$true)
        Invoke-ProductionStep $machine
        $winners = @($pair | Where-Object { $stock.CountItems($catalogRecipes[$_].ProducedItems[0].Item) })
        if ($winners.Count -ne 1) { throw "Expected exactly one project per tick: $name" }
        $firstId = $winners[0]
        $secondId = if ($pair[0] -eq $firstId) { $pair[1] } else { $pair[0] }
        $first = $catalogRecipes[$firstId].ProducedItems[0]
        $second = $catalogRecipes[$secondId].ProducedItems[0]
        if ($stock.CountItems($first.Item) -ne $first.Amount) { throw "Wrong first delivery at $name" }
        foreach ($part in $funds.Keys) {
            $cost = [int]$projects[$firstId].inputs[[string]$part]
            if ($stock.CountItems($part) -ne ($funds[$part] - $cost)) { throw "Mixed debit at $name" }
            if ($cost) { $stock.Modify($part,[single]$cost) }
        }
        $stock.Modify($first.Item,[single]($projects[$firstId].cap - $first.Amount))
        Invoke-ProductionStep $machine
        if ($stock.CountItems($first.Item) -ne $projects[$firstId].cap -or
            $stock.CountItems($second.Item) -ne $second.Amount) { throw "Stock blocked next project at $name" }
        foreach ($part in $funds.Keys) {
            $cost = [int]$projects[$secondId].inputs[[string]$part]
            if ($stock.CountItems($part) -ne ($funds[$part] - $cost)) { throw "Second debit failed at $name" }
        }
        $throttle++
    }
}
Write-Output "$Target $throttle two-project throttle and full-stock handoffs passed"

# HH-18 / HH-19. The depot has a fixed forming bench and two configurable
# stations. Probe every depot insert recipe with exactly one funded batch.
function New-DepotGenerator([string]$id, $owner = $manager) {
    $name = if ($projects[$id].line -eq 'forming') { 'tsmhh_forming_bench' }
        else { 'tsmhh_depot_' + $projects[$id].line }
    $machine = New-TestGenerator $name $owner
    if (!$machine.SetConversionState($catalogRecipes[$id].GetHash(),$enabled)) { throw "Cannot enable $id" }
    $active.SetValue($machine,$true)
    return $machine
}
foreach ($id in $depotRecipes.Keys) {
    $stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
    $ledgers[$prep.OutputResource] = $stock
    $recipe = $depotRecipes[$id]
    $machine = New-DepotGenerator $id
    foreach ($part in $recipe.ConsumedItems) { $stock.Modify($part.Item,[single]$part.Amount) }
    Invoke-ProductionStep $machine
    Assert-InputBalance $stock $recipe 0
    if ($stock.CountItems($recipe.ProducedItems[0].Item) -ne $projects[$id].amount) { throw "Depot yield: $id" }
    Assert-StationIdle $machine $recipe
}
# HH-04 / HH-09. Use a single buffer per round. Different stages share one
# manager, and another station has enough stock to cover any missing batch.
$blank,$circuit,$mechanism,$optic = foreach ($id in 'tsmhh_blank','tsmhh_circuit','tsmhh_mechanism','tsmhh_optic') {
    $catalogRecipes[$id].ProducedItems[0].Item
}
$press = New-DepotGenerator tsmhh_blank
$board = New-DepotGenerator tsmhh_circuit
$lens = New-DepotGenerator tsmhh_optic
$drive = New-DepotGenerator tsmhh_mechanism
$twin = New-DepotGenerator tsmhh_mechanism
$stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
$ledgers[$prep.OutputResource] = $stock
$stock.Modify($lot,[single]25)
$peerSite = [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($siteType)
$siteType.GetProperty('ResourceManager',$flags).SetValue($peerSite,$secondManager)
$peerStock = $ctor.Invoke(@($resource.psobject.BaseObject,$secondManager,$null))
$peerLedgers = $secondManager.GetType().GetField('ResourcesByIdentifier',$flags).GetValue($secondManager)
$peerLedgers[$prep.OutputResource] = $peerStock
$peerStock.Modify($blank,[single]2)
$peerStock.Modify($circuit,[single]1)
$peerDrive = New-DepotGenerator tsmhh_mechanism $secondManager
function Assert-DepotRound([array]$order, [int]$lots, [int]$blanks, [int]$boards, [int]$drives, [int]$lenses) {
    $shared.Clear()
    foreach ($machine in $order) { $null = $tick.Invoke($machine,@($site,$shared)) }
    if ($stock.CountItems($lot) -ne $lots -or $stock.CountItems($blank) -ne $blanks -or
        $stock.CountItems($circuit) -ne $boards -or $stock.CountItems($mechanism) -ne $drives -or
        $stock.CountItems($optic) -ne $lenses -or $peerStock.CountItems($blank) -ne 2 -or
        $peerStock.CountItems($circuit) -ne 1 -or $peerStock.CountItems($mechanism) -or $peerStock.CountItems($optic)) {
        throw "Unexpected depot stock: expected $lots lots, $blanks blanks, $boards boards, $drives drives, $lenses lenses"
    }
}
# Compete for two blanks in both orders, changing electronics projects
# between rounds. No round runs more than the fixed bench and two inserts.
Assert-DepotRound @($press,$board) 21 2 2 0 0
Assert-DepotRound @($drive,$lens) 21 0 1 1 0
Assert-DepotRound @($press,$board) 17 2 3 1 0
Assert-DepotRound @($lens,$drive) 16 1 3 1 1
foreach ($n in 1..3) { Assert-DepotRound @($press,$drive) (16-2*$n) 1 (3-$n) (1+$n) 1 }
Assert-DepotRound @($press,$board,$drive) 6 1 1 5 1
$active.SetValue($drive,$false)
Assert-DepotRound @($press,$board,$drive) 2 3 3 5 1
$active.SetValue($twin,$false)
Assert-DepotRound @($press,$twin,$drive) 0 5 3 5 1
foreach ($machine in $drive,$twin) { $active.SetValue($machine,$true) }
Assert-DepotRound @($drive,$twin) 0 3 2 6 1
$stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$stock.Save()))
$ledgers[$prep.OutputResource] = $stock
Assert-DepotRound @($twin,$drive) 0 3 2 6 1
$stock.Modify($mechanism,[single]-1)
Assert-DepotRound @($twin,$drive) 0 1 1 6 1
$shared.Clear()
$null = $tick.Invoke($peerDrive,@($peerSite,$shared))
if ($peerStock.CountItems($blank) -or $peerStock.CountItems($circuit) -or $peerStock.CountItems($mechanism) -ne 1 -or
    $stock.CountItems($blank) -ne 1 -or $stock.CountItems($circuit) -ne 1 -or $stock.CountItems($mechanism) -ne 6 -or
    $stock.CountItems($optic) -ne 1 -or $stock.CountItems($lot)) { throw 'Peer production leaked across sites' }
Write-Output "$Target $($depotRecipes.Count) depot projects, both orders, pause, twin cap, XML reload and peer production OK"

# HH-16 timing sample. Time only the active generator loop, including
# reflection and resetting the per-step result buffer. Never gate on speed.
$warmup = 100
$iterations = 2000
$budget = $warmup + $iterations
$mine = $ctor.Invoke(@($oreResource.psobject.BaseObject,$manager,$null))
$stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
$ledgers[$prep.ResourceIdentifier] = $mine
$ledgers[$prep.OutputResource] = $stock
$mine.Modify($steel,[single](2 * $budget))
$mine.Modify($plastic,[single]$budget)
$packer = New-TestGenerator 'tsmhh_packingbench'
$active.SetValue($packer,$true)
if (!$packer.SetConversionState($prep.GetHash(),$enabled)) { throw 'Cannot enable timing fixture' }
$invokeArgs = @($site,$shared)
for ($i = 0; $i -lt $warmup; $i++) {
    $shared.Clear()
    $null = $tick.Invoke($packer,$invokeArgs)
}
$timer = [Diagnostics.Stopwatch]::StartNew()
for ($i = 0; $i -lt $iterations; $i++) {
    $shared.Clear()
    $null = $tick.Invoke($packer,$invokeArgs)
}
$timer.Stop()
if ($stock.CountItems($lot) -ne $budget -or $mine.CountItems($steel) -or $mine.CountItems($plastic)) {
    throw 'Supply generation mismatch during timing'
}
Write-Output ("{0} {1} active single-lot ticks in {2:F2} ms, {3:F0} ticks/s (isolated, reflection included)" -f
    $Target,$iterations,$timer.Elapsed.TotalMilliseconds,($iterations / $timer.Elapsed.TotalSeconds))
Write-Output 'Isolated ticks only. Activation supplied, no dwellers, entity delivery, campaign or multiplayer.'
