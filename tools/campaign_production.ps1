#Requires -Version 7.2
# HH-02, HH-04, HH-07, HH-09, HH-17, HH-18. Shared setup and checks for fresh client and server campaigns.
# Dot-source after choosing the game and DLC assemblies. Save tests reuse this inventory.
# Compare the loaded registry to the manifest, including fixed room hardware.
$addonRoot = 'LocalMods/TSMHomeHarbor'
$manifest = [Xml.Linq.XElement]::Load("$addonRoot/filelist.xml")
$declared = foreach ($entry in $manifest.Descendants('Item')) {
    $path = $entry.Attribute('file').Value.Replace('%ModDir%', $addonRoot)
    foreach ($node in [Xml.Linq.XElement]::Load($path).Elements('Item')) {
        $node.Attribute('identifier').Value
    }
}
if (!$declared -or (Compare-Object @($declared) @($added.Identifier.Value))) {
    throw 'Loaded add-on items differ from the manifest'
}
function Get-DlcType([string]$name) { $dlc.GetType('HomeAndHarbor.' + $name,$true) }
$rmType = Get-DlcType ResearchManager
$builder = Get-DlcType OutpostBuilder
$pair = @($campaign,$null)
$getResearch = $rmType.GetMethod('TryGetResearchManagerForCampaign',$static)
if (!$getResearch.Invoke($null,$pair)) { throw 'No campaign research manager' }
$research = $pair[1]
$sType = Get-DlcType PersistentOutpostData
$getSite = $sType.GetMethod('GetPersistentOutpostData',$static)
$location = $map.CurrentLocation
$site = $getSite.Invoke($null,@($location))
$modules = (Get-DlcType PurchasableOutpostModulePrefab)::Prefabs
$room = $modules | Where-Object { $_.Identifier.Value -eq 'tsmhh_manufacturing_module' }
$depot = $modules | Where-Object { $_.Identifier.Value -eq 'tsmhh_depot_module' }
if (!$depot) { throw 'Processing depot module not registered' }
$required = $builder.GetMethod('HasRequiredResearch',$static)
$technologies = @{}
foreach ($t in (Get-DlcType TechnologyPrefab)::Prefabs) { $technologies.Add($t.Identifier.Value,$t) }

# Ownership and generator activation are test inputs. No NPC assignment is simulated.
$site.SetPlayerOwned($true,$false,$false,$false)
$generatorType = Get-DlcType 'ResourceGenerator'
$generatorCtor = $generatorType.GetConstructors($instance)[0]
$active = $generatorType.GetProperty('IsActive',$instance)
$tick = $generatorType.GetMethod('Tick',$instance)
$shared = [Activator]::CreateInstance($tick.GetParameters()[1].ParameterType.GetElementType())
function New-Generator([string]$file,[string]$name) {
    $root = [Xml.Linq.XElement]::Load($file)
    $node = $root.Descendants() | Where-Object { $_.Attribute('identifier').Value -eq $name -and $_.Element('WorkstationComponent') }
    $xml = $node.Element('WorkstationComponent').Element('ResourceGenerator')
    $generatorCtor.Invoke(@($xml.psobject.BaseObject,$null,$site.ResourceManager,$name))
}
$desk = New-Generator 'LocalMods/TSMHomeHarbor/Map/RoomItems.xml' 'tsmhh_room_research'

$starter = New-Generator 'DLC/Home & Harbor/Content/Items/Workstations.xml' 'outpostmanagerworkstation'
$site.ResourceGenerators.Add($starter)
$checkTech = $rmType.GetMethod('HasAllPrerequisites',$instance)
function Test-Gate([string]$key) { $checkTech.Invoke($research,@($technologies[$key].psobject.BaseObject)) }
function Invoke-GeneratorTick($gen) {
    $shared.Clear()
    $null = $tick.Invoke($gen,@($site,$shared))
}
if (Test-Gate 'powergrid') { throw 'Inactive workstation enabled research' }
$active.SetValue($starter,$true)
if (!(Test-Gate 'powergrid')) { throw 'Active workstation failed to enable research' }
$research.SelectActiveResearch($technologies['powergrid'])
Invoke-GeneratorTick $starter
if ($research.ActiveResearch.Progress -ne 1) { throw 'Expected one research point' }

Invoke-GeneratorTick $starter
if (!(Test-Gate 'engineering')) { throw 'Engineering not unlocked' }
$research.SelectActiveResearch($technologies['engineering'])
1..3 | ForEach-Object { Invoke-GeneratorTick $starter }
if ($required.Invoke($null,@($room.psobject.BaseObject))) { throw 'Room unlocked too soon' }
Invoke-GeneratorTick $starter
if (!$required.Invoke($null,@($room.psobject.BaseObject))) { throw 'Room still locked' }
$active.SetValue($starter,$false)
$site.ResourceGenerators.Add($desk)
$active.SetValue($desk,$true)
$inserts = @{}
foreach ($item in $added) {
    if ($item.Identifier.Value -like 'tsmhh_*_insert') { $inserts.Add($item.Identifier.Value,$item) }
}
if ($inserts.Count -ne $lines.Count) { throw 'Missing bay inserts' }
$swapGate = $builder.GetMethod("CanSwapSubmarineItem",$static)
function Test-Swap([string]$key) { $swapGate.Invoke($null,@($null,$inserts[$key + '_insert'].psobject.BaseObject,$location)) }
function Assert-DepotGate([string]$line, [bool]$ready) {
    if ($line -eq 'forming') {
        $unlocked = $required.Invoke($null,@($depot.psobject.BaseObject))
    } elseif ($line -in 'electronics','armament') {
        $hardware = $added | Where-Object { $_.Identifier.Value -eq "tsmhh_depot_$line" }
        $unlocked = $swapGate.Invoke($null,@($null,$hardware.psobject.BaseObject,$location))
    } else { return }
    if ($unlocked -ne $ready) { throw "Depot gate failed for $line, expected $ready" }
}
$advanced = New-Generator 'DLC/Home & Harbor/Content/Items/Extensions/ItemExtensions.xml' 'op_researchterminal'

$site.ResourceGenerators.Add($advanced)

$done = 0
foreach ($line in $lines) {
    $key = 'tsmhh_' + $line.key
    $tech = $technologies[$key]
    if ($line.tier -eq 'advanced' -and !$advanced.IsActive) {
        if ((Test-Gate $key)) { throw 'Basic bypass' }
        $active.SetValue($advanced,$true)
    }
    if (!(Test-Gate $key) -or (Test-Swap $key)) { throw "bad initial gate $key" }
    $research.SelectActiveResearch($tech)
    for ($i = 1; $i -lt $tech.Cost; $i++) { Invoke-GeneratorTick $desk }
    if ($research.ActiveResearch.Progress -ne ($tech.Cost - 1) -or (Test-Swap $key)) { throw "early swap $key" }
    Assert-DepotGate $line.key $false
    Invoke-GeneratorTick $desk
    Assert-DepotGate $line.key $true
    if (!$research.IsFinished($tech) -or !(Test-Swap $key)) { throw "failed $key" }
    $done++
    if ($key -eq 'tsmhh_armor') {
        $active.SetValue($advanced,$true)
        if ((Test-Gate 'tsmhh_armament') -or (Test-Gate 'tsmhh_armory')) { throw 'Missing branch ignored' }
        $active.SetValue($advanced,$false)
    }
}
"Engineering gate and $done research / swap gates passed"

# Compete for four lots at the first station. The other station must retain all four.
$funds = $site.ResourceManager.GetType().GetField('ResourcesByIdentifier',$instance)
$stock = $funds.GetValue($site.ResourceManager)
$keys = @{}
foreach ($k in $stock.Keys) { $keys[$k.Value] = $k }
$otherLocation = $map.Locations | Where-Object { $_.HasOutpost() -and $_ -ne $location -and $_.Type.Identifier.Value -eq 'Outpost' } | Select-Object -First 1
$other = $getSite.Invoke($null,@($otherLocation.psobject.BaseObject))
$peer = $funds.GetValue($other.ResourceManager)
$mine = $stock[$keys['goods_mining']]
$goods = $stock[$keys['workstation_goods']]
$make = Get-DlcType 'ResourceGenerator+ConvertedItem'
$state = [Enum]::Parse((Get-DlcType 'ResourceGenerator+ConversionState'),'Enabled')
function Get-ConversionKey([string]$file,[string]$bench,[string]$project) {
    $root = [Xml.Linq.XElement]::Load($file)
    $node = $root.Descendants('ConvertItem') | Where-Object {
        $_.Parent.Parent.Parent.Attribute('identifier').Value -eq $bench -and
        $_.Element('ProducedItem').Attribute('item').Value -eq $project
    }
    $recipe = $make.GetMethod('FromXml',$static).Invoke($null,@($node.psobject.BaseObject, $bench))
    return $recipe.GetHash()
}
function Enable-Project([string]$file,[string]$bench,[string]$project) {
    $gen = New-Generator $file $bench
    $hash = Get-ConversionKey $file $bench $project
    if (!$gen.SetConversionState($hash,$state)) { throw 'Switch failed' }
    $active.SetValue($gen,$true)
    $site.ResourceGenerators.Add($gen)
    return $gen
}
$part = 'LocalMods/TSMHomeHarbor/Items.xml'
$roomFile = 'LocalMods/TSMHomeHarbor/Map/RoomItems.xml'
$packer = Enable-Project $part 'tsmhh_packingbench' 'tsmhh_supplylot'
$former = Enable-Project $part 'tsmhh_forming_bench' 'tsmhh_blank'
$bench = Enable-Project $part 'tsmhh_outfit_bench' 'tsm_weaponbackpack_new'
$insert = Enable-Project $roomFile 'tsmhh_armor_insert' 'tsm_general_vest'
$ids = @{}
foreach ($item in $items) { $ids[$item.Identifier.Value] = $item.Identifier }
$steel = $ids['steel']
$plastic = $ids['plastic']
$lot = $ids['tsmhh_supplylot']
$backpack = $ids['tsm_weaponbackpack_new']
$vest = $ids['tsm_general_vest']
$blank = $ids['tsmhh_blank']
$fabric = $ids['tsmhh_fabric']
# First convert four lots to two blanks and two fabric units. Keep another four
# for the two competing project routes. No manufactured items are preloaded.
$mine.Modify($steel,[single]16)
$mine.Modify($plastic,[single]8)
$peer[$keys['workstation_goods']].Modify($lot,[single]4)
1..8 | ForEach-Object { Invoke-GeneratorTick $packer }
if ($mine.CountItems($steel) -or $mine.CountItems($plastic) -or $goods.CountItems($lot) -ne 8) {
    throw 'Packing debit or lot count incorrect'
}
Invoke-GeneratorTick $former
$blankKey = Get-ConversionKey $part 'tsmhh_forming_bench' 'tsmhh_blank'
$fabricKey = Get-ConversionKey $part 'tsmhh_forming_bench' 'tsmhh_fabric'
$off = [Enum]::Parse((Get-DlcType 'ResourceGenerator+ConversionState'),'Disabled')
if (!$former.SetConversionState($blankKey,$off) -or !$former.SetConversionState($fabricKey,$state)) {
    throw 'Cannot switch the forming project'
}
Invoke-GeneratorTick $former
if ($goods.CountItems($lot) -ne 4 -or $goods.CountItems($blank) -ne 2 -or
    $goods.CountItems($fabric) -ne 2) { throw 'Wrong intermediate yield or debit' }
Invoke-GeneratorTick $bench
Invoke-GeneratorTick $insert
"lots $($goods.CountItems($lot)) pack $($goods.CountItems($backpack)) vest $($goods.CountItems($vest)) other $($peer[$keys['workstation_goods']].CountItems($lot))"

function Assert-Inventory($localGoods,$remoteGoods) {
    if ($localGoods.CountItems($lot) -ne 1 -or $localGoods.CountItems($backpack) -ne 1 -or
        $localGoods.CountItems($blank) -ne 2 -or $localGoods.CountItems($fabric) -ne 2 -or
        $localGoods.CountItems($vest) -or $remoteGoods.CountItems($lot) -ne 4 -or
        $remoteGoods.CountItems($blank) -or $remoteGoods.CountItems($fabric)) {
        throw 'Unexpected shared budget or cross-location stock'
    }
}
Assert-Inventory $goods $peer[$keys['workstation_goods']]
