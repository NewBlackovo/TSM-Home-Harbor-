#Requires -Version 7.2
# HH-03, HH-08, HH-09, HH-12. Fresh process only. Run the full native checks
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
function New-TestGenerator([string]$name) {
    $xml = $definitions[$name]
    return $generatorCtor.Invoke(@($xml.psobject.BaseObject,$null,$manager,$name))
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

$tested = 0
foreach ($id in $products.Keys) {
    $mine = $ctor.Invoke(@($oreResource.psobject.BaseObject,$manager,$null))
    $stock = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$null))
    $ledgers[$prep.ResourceIdentifier] = $mine
    $ledgers[$prep.OutputResource] = $stock
    $recipe = $catalogRecipes[$id]
    $price = [int]$recipe.ConsumedItems[0].Amount
    $product = $recipe.ProducedItems[0].Item
    $prefix = 'tsmhh_' + $products[$id].line
    $desk = New-TestGenerator ($prefix + '_bench')
    $insert = New-TestGenerator ($prefix + '_insert')
    $packers = @((New-TestGenerator 'tsmhh_packingbench'),(New-TestGenerator 'tsmhh_room_receiving'))
    $mine.Modify($steel,[single](4*$price))
    $mine.Modify($plastic,[single](2*$price))
    foreach ($station in $packers + @($desk,$insert)) {
        $active.SetValue($station,$true)
        Invoke-ProductionStep $station
        $active.SetValue($station,$false)
        $key = if ($station -in $packers) { $prep.GetHash() } else { $recipe.GetHash() }
        if (!$station.SetConversionState($key,$enabled)) { throw "Unexpected initial switch for $id" }
        Invoke-ProductionStep $station
        if ($mine.CountItems($steel) -ne 4*$price -or $mine.CountItems($plastic) -ne 2*$price -or
            $stock.CountItems($lot) -or $stock.CountItems($product)) { throw "Inactive generator changed stock: $id" }
        $active.SetValue($station,$true)
    }
    # Output is always produced by Tick, never injected. Alternate the packers.
    for ($batch=1; $batch -le 2*$price; $batch++) {
        Invoke-ProductionStep $packers[$batch % 2]
        if ($stock.CountItems($lot) -ne $batch -or $mine.CountItems($steel) -ne 4*$price-2*$batch -or
            $mine.CountItems($plastic) -ne 2*$price-$batch) { throw "Packing imbalance: $id" }
        if ($batch -lt $price) { Invoke-ProductionStep $desk }
    }
    Invoke-ProductionStep $desk
    Invoke-ProductionStep $insert
    if ($stock.CountItems($product) -ne 1 -or $stock.CountItems($lot) -ne $price) {
        throw "Delivery or duplicate cap failed: $id"
    }
    $restored = $ctor.Invoke(@($resource.psobject.BaseObject,$manager,$stock.Save()))
    $ledgers[$prep.OutputResource] = $restored
    Invoke-ProductionStep $insert
    if ($restored.CountItems($product) -ne 1 -or $restored.CountItems($lot) -ne $price) {
        throw "Cap failed after ledger reload: $id"
    }
    $restored.Modify($product,[single]-1)
    Invoke-ProductionStep $insert
    if ($restored.CountItems($product) -ne 1 -or $restored.CountItems($lot)) { throw "Restock failed: $id" }
    $tested++
}
Write-Output "$Target $tested full generator cycles: ore -> lots -> product, cap, ledger reload, removal and restock"
Write-Output 'Isolated ticks only. Activation supplied, no dwellers, entity delivery, campaign or multiplayer.'
