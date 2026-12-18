#Requires -Version 7.2
# Internal child process for campaign_native.ps1. Only run on its throwaway copy.
param(
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][ValidateSet('Control','NoDlc','NoTsm','Neither','Full')][string]$Case
)
$ErrorActionPreference = 'Stop'
$game = (Resolve-Path -LiteralPath $Fixture).Path
if ((Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$') { throw 'Expected temporary fixture' }
$lines = Get-Content -Raw -Encoding utf8 -LiteralPath "$PSScriptRoot/../data/industry.json" | ConvertFrom-Json -AsHashtable
$noDlc = $Case -in 'NoDlc','Neither'
$noTsm = $Case -in 'NoTsm','Neither'
$control = $Case -eq 'Control'
"Testing $Case"

[Environment]::CurrentDirectory = $game
Set-Location -LiteralPath $game
$null = [Reflection.Assembly]::LoadFrom("$game/XNATypes.dll")
$physics = [Reflection.Assembly]::LoadFrom("$game/Farseer.NetStandard.dll")
$base = [Reflection.Assembly]::LoadFrom("$game/DedicatedServer.dll")
$static = [Reflection.BindingFlags]'Static,Public,NonPublic'
$instance = [Reflection.BindingFlags]'Instance,Public,NonPublic'
function Get-TestType([string]$name) { $base.GetType("Barotrauma.$name",$true) }
$main = Get-TestType GameMain
$worldType = $physics.GetType('FarseerPhysics.Dynamics.World')
$main.GetProperty("World",$static).SetValue($null,[Activator]::CreateInstance($worldType))
$main.GetProperty("MainThread",$static).SetValue($null,[Threading.Thread]::CurrentThread)
$settings = Get-TestType GameSettings
$configField = $settings.GetField('currentConfig',$static)
$cfg = $configField.FieldType.GetMethod('GetDefault',$static).Invoke($null,@())
$configField.SetValue($null,$cfg)
$manager = Get-TestType ContentPackageManager
$enabled = Get-TestType 'ContentPackageManager+EnabledPackages'
$type = Get-TestType RegularPackage
(Get-TestType CoreEntityPrefab).GetMethod("InitCorePrefabs",$static).Invoke($null,@())
(Get-TestType GameModePreset).GetMethod("Init",$static).Invoke($null,@())
$manager.GetMethod('LoadVanillaFileList',$static).Invoke($null,@())
$vanilla = $manager::VanillaCorePackage
"Vanilla: $($vanilla.Name)"
$enabled.GetMethod("SetCore",$static).Invoke($null,(,$vanilla))
"Core loaded: $($enabled::Core.Name)"
# Deliberately request an unsorted list to exercise dependency ordering.
$paths = @()
if (!$NoDlc) { $paths += 'DLC/Home & Harbor' }
if (!$NoTsm) { $paths += 'LocalMods/TSM' }
$paths += 'LocalMods/LuaCsForBarotrauma'
if (!$Control) { $paths += 'LocalMods/TSMHomeHarbor' }
$packages = [Array]::CreateInstance($type,$paths.Count)
for ($i = 0; $i -lt $paths.Count; $i++) {
    $f = $paths[$i]+'/filelist.xml'
    $package = $type.GetConstructors($instance)[0].Invoke(@([xml.linq.xdocument]::Load($f), $f))
    "Package: $($package.Name) files=$(@($package.AllFiles).Count) fatal=$($package.FatalLoadErrors.Length)"
    if ($package.FatalLoadErrors.Count) { throw "Malformed package: $f" }
    if ($paths[$i] -eq 'LocalMods/TSMHomeHarbor') { $addon = $package }
    $packages.SetValue($package.psobject.BaseObject,$i)
}
$method = $enabled.GetMethod('TryReOrderPackagesToMatchDependencies',$static)
$list = [Activator]::CreateInstance($method.GetParameters()[0].ParameterType)
$list.AddRange($packages)
$sorted = $method.Invoke($null,(,$list))
if (!$sorted -and !$noTsm -and !$noDlc) { throw 'Automatic mod ordering failed' }
$packages = $list.ToArray()
"Requested: "+($packages.Name -join ', ')
$enabled.GetMethod('SetRegular',$static).Invoke($null,(,$packages))
"Active: "+($enabled::Regular.Name -join ', ')
$items = (Get-TestType ItemPrefab)::Prefabs

$failed = @($enabled::FailedRegular)
$added = @($items | Where-Object { $_.Identifier.Value -like 'tsmhh_*' })
"Active items $(@($items).Count), add-on $($added.Count), failed packages $($failed.Count)"
$dispatch = @((Get-TestType EventPrefab)::Prefabs | Where-Object Identifier -eq 'tsmhh_reserve_order')
if ($dispatch.Count -ne [int]($Case -eq 'Full')) { throw 'Unexpected dispatch registration' }
if ($noDlc -or $noTsm) {
    if ($failed.Count -ne 1 -or $failed[0] -ne $addon -or $added.Count -or
        @($enabled::Regular).Count -ne ($paths.Count - 1)) { throw 'Missing dependency not isolated' }
    return
}
if ($failed.Count -or @($enabled::Regular).Count -ne $paths.Count) { throw 'Package load failed' }
if ($control) {
    if ($added.Count) { throw 'Unexpected control items' }
    return
}
if ($added.Count -ne 2 * $lines.Count + 6) { throw 'Incorrect number of add-on items' }

# Construct the server context and campaign without starting a network listener.
(Get-TestType SubmarineInfo).GetMethod('RefreshSavedSubs',$static).Invoke($null,@())
(Get-TestType Screen).GetMethod('SelectNull',$static).Invoke($null,@())
$lobby = (Get-TestType NetLobbyScreen).GetConstructors($instance)[0].Invoke(@())
$main.GetField('NetLobbyScreen',$static).SetValue($null,$lobby)
$serverCtor = (Get-TestType Networking.GameServer).GetConstructors($instance)[0]
$server = $serverCtor.Invoke(@('Local HH test',27060,27061,$false,'',$false,2,$null,$null))
$main.GetField('Server',$static).SetValue($null,$server)
$mode = (Get-TestType GameModePreset).GetField('MultiPlayerCampaign',$static).GetValue($null)
$sub = (Get-TestType SubmarineInfo).GetConstructors($instance).Where({ $_.GetParameters().Length -eq 5 })[0].Invoke(@('Content/Submarines/Dugong.sub',$null,$null,$true,$false))
$settings = (Get-TestType CampaignSettings).GetConstructors($instance).Where({ $_.GetParameters().Length -eq 0 })[0].Invoke(@())
$targetPath = (Get-TestType CampaignDataPath).GetMethod("CreateRegular",$static).Invoke($null,@([string](Join-Path $game 'Data/Saves/matrix.save')))
$play = (Get-TestType GameSession).GetConstructors($instance).Where({ $_.GetParameters().Length -eq 7 })[0]
$seed = "Harbor033"
$identifiers = [Array]::CreateInstance($play.GetParameters()[5].ParameterType.GetGenericArguments()[0],0)
$session = $play.Invoke(@($sub,$targetPath,$mode,$settings,$seed,$identifiers,$null))
$campaign = $session.Campaign
"Campaign: $($campaign.GetType().Name) $($session.SubmarineInfo.Name) $($campaign.Bank.Balance)"
$map = $campaign.Map
"Map: $($map.Locations.Count) locations, seed $seed"
$dlc = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object FullName -like 'HomeAndHarborServer,*'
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
    Invoke-GeneratorTick $desk
    if (!$research.IsFinished($tech) -or !(Test-Swap $key)) { throw "failed $key" }
    $done++
    if ($key -eq 'tsmhh_armor') {
        $active.SetValue($advanced,$true)
        if (Test-Gate 'tsmhh_armory') { throw 'Missing branch ignored' }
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
function Enable-Project([string]$file,[string]$bench,[string]$project) {
    $gen = New-Generator $file $bench
    $root = [Xml.Linq.XElement]::Load($file)
    $node = $root.Descendants('ConvertItem') | Where-Object {
        $_.Parent.Parent.Parent.Attribute('identifier').Value -eq $bench -and
        $_.Element('ProducedItem').Attribute('item').Value -eq $project
    }
    $recipe = $make.GetMethod('FromXml',$static).Invoke($null,@($node.psobject.BaseObject, $bench))
    if (!$gen.SetConversionState($recipe.GetHash(),$state)) { throw 'Switch failed' }
    $active.SetValue($gen,$true)
    $site.ResourceGenerators.Add($gen)
    return $gen
}
$part = 'LocalMods/TSMHomeHarbor/Items.xml'
$roomFile = 'LocalMods/TSMHomeHarbor/Map/RoomItems.xml'
$packer = Enable-Project $part 'tsmhh_packingbench' 'tsmhh_supplylot'
$bench = Enable-Project $part 'tsmhh_outfit_bench' 'tsm_weaponbackpack_new'
$insert = Enable-Project $roomFile 'tsmhh_armor_insert' 'tsm_general_vest'
$ids = @{}
foreach ($item in $items) { $ids[$item.Identifier.Value] = $item.Identifier }
$steel = $ids['steel']
$plastic = $ids['plastic']
$lot = $ids['tsmhh_supplylot']
$backpack = $ids['tsm_weaponbackpack_new']
$vest = $ids['tsm_general_vest']
$mine.Modify($steel,[single]8)
$mine.Modify($plastic,[single]4)
$peer[$keys['workstation_goods']].Modify($lot,[single]4)
1..4 | ForEach-Object { Invoke-GeneratorTick $packer }
if ($mine.CountItems($steel) -or $mine.CountItems($plastic) -or $goods.CountItems($lot) -ne 4) {
    throw 'Packing debit or lot count incorrect'
}
Invoke-GeneratorTick $bench
Invoke-GeneratorTick $insert
"lots $($goods.CountItems($lot)) pack $($goods.CountItems($backpack)) vest $($goods.CountItems($vest)) other $($peer[$keys['workstation_goods']].CountItems($lot))"

function Assert-Inventory($localGoods,$remoteGoods) {
    if ($localGoods.CountItems($lot) -ne 1 -or $localGoods.CountItems($backpack) -ne 1 -or
        $localGoods.CountItems($vest) -or $remoteGoods.CountItems($lot) -ne 4) {
        throw 'Unexpected shared budget or cross-location stock'
    }
}
Assert-Inventory $goods $peer[$keys['workstation_goods']]
# XML save / reload only. No compressed player save or live round.
$saveXml = Join-Path $game 'Data/Saves/harbor.xml'
$session.Save($saveXml,$false)
$data = [xml.linq.xdocument]::Load($saveXml)
"session XML $($data.Root.Name) $($data.ToString().Length) research $(@($data.Descendants('ResearchManager')).Count)"
$reloaded = (Get-TestType MultiPlayerCampaign).GetMethod("LoadNew",$static).Invoke($null,@($data.Root.Element('MultiPlayerCampaign')))
$pair = @($reloaded,$null)
$ok = $getResearch.Invoke($null,$pair)
if (!$ok -or $reloaded.Map.Locations.Count -ne $map.Locations.Count -or
    $reloaded.Map.CurrentLocation.Type.Identifier.Value -ne 'PlayerOutpost') {
    throw 'Campaign map or ownership failed to reload'
}

$rsite = $getSite.Invoke($null,@($reloaded.Map.CurrentLocation))
$rgoods = $funds.GetValue($rsite.ResourceManager)[$keys['workstation_goods']]
$rother = $getSite.Invoke($null,@($reloaded.Map.Locations[$map.Locations.IndexOf($otherLocation)]))
$rpeer = $funds.GetValue($rother.ResourceManager)[$keys['workstation_goods']]
Assert-Inventory $rgoods $rpeer
foreach ($key in @('powergrid','engineering') + @($lines | ForEach-Object { 'tsmhh_' + $_.key })) {
    if (!$pair[1].IsFinished($technologies[$key])) { throw "Lost research on reload: $key" }
}
"Session XML reload passed: $($reloaded.Map.Locations.Count) locations, $($done + 2) research gates, two separate balances"

# Verify save and message handling before the in-world fixture changes the station.
& (Join-Path $PSScriptRoot 'persistence_case.ps1')
. (Join-Path $PSScriptRoot 'station_case.ps1')
& (Join-Path $PSScriptRoot 'dispatch_case.ps1') -Carrier $worker
