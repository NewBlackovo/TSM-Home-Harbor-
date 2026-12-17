# Run each target in a fresh PowerShell 7 process. No game session is started.
param(
    [Parameter(Mandatory)][string]$Game,
    [Parameter(Mandatory)][ValidateSet('Client','Server')][string]$Target
)
$ErrorActionPreference = 'Stop'
$assembly = if ($Target -eq 'Client') { 'Barotrauma' } else { 'DedicatedServer' }
$base = [Reflection.Assembly]::LoadFrom((Join-Path $Game "$assembly.dll"))
$dlc = [Reflection.Assembly]::LoadFrom((Join-Path $Game "DLC/Home & Harbor/Windows/net8.0/HomeAndHarbor$Target.dll"))
$pack = Join-Path $PSScriptRoot '../package'
$manifest = [Xml.Linq.XElement]::Load((Join-Path $pack 'filelist.xml'))
$items = [Xml.Linq.XElement]::Load((Join-Path $pack 'Items.xml'))
$depType = $base.GetType('Barotrauma.ContentPackage+Dependency', $true)
$condType = $base.GetType('Barotrauma.ContentPackage+FileConditional', $true)
$flags = [Reflection.BindingFlags]'Public,NonPublic,Instance'
$condition = $condType.GetConstructors($flags)[0].Invoke((, $manifest.Element("FileGroup").Element("Conditional")))
$dependencies = foreach ($node in $manifest.Elements('Dependency')) {
    $depType.GetConstructors($flags)[0].Invoke(@($null, $node.psobject.BaseObject))
}
foreach ($mask in 0..3) {
    $present = [Array]::CreateInstance($depType, [int](($mask -band 1) + ($mask -shr 1)))
    $index = 0
    foreach ($i in 0..1) {
        if ($mask -band (1 -shl $i)) { $present.SetValue($dependencies[$i].psobject.BaseObject, $index++) }
    }
    $matchesGroup = $condType.GetMethod('Match',$flags).Invoke($condition, (, $present))
    if ($matchesGroup -ne ($mask -eq 3)) { throw "Unexpected FileGroup match for mask $mask" }
}
Write-Output "$Target dependency matrix OK"
$conversion = $dlc.GetType('HomeAndHarbor.ResourceGenerator+ConvertedItem', $true)
$node = $items.Descendants('ConvertItem') | Select-Object -First 1
$recipe = $conversion.GetMethod('FromXml', [Reflection.BindingFlags]'Static,Public,NonPublic').Invoke($null, @($node.psobject.BaseObject, 'tsmhh_packingbench'))
$inputs = ($recipe.ConsumedItems | ForEach-Object { "$($_.Item)=$($_.Amount)" }) -join ','
$outputs = ($recipe.ProducedItems | ForEach-Object { "$($_.Item)=$($_.Amount)" }) -join ','
if ($inputs -cne 'steel=2,plastic=1' -or $outputs -cne 'tsm_metalcrate=1' -or
    $recipe.EnabledByDefault -or [string]$recipe.ResourceIdentifier -cne 'goods_mining' -or
    [string]$recipe.OutputResource -cne 'workstation_goods') {
    throw "Unexpected conversion $inputs -> $outputs"
}
Write-Output "$Target native XML OK ($inputs -> $outputs, disabled by default)"
