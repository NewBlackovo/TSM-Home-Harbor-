#Requires -Version 7.2
# Internal child process for campaign_native.ps1. Only run on its throwaway copy.
param(
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][ValidateSet('Control','NoDlc','NoTsm','Neither','Full','Freight')][string]$Case
)
$ErrorActionPreference = 'Stop'
$game = (Resolve-Path -LiteralPath $Fixture).Path
if ((Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$') { throw 'Expected temporary fixture' }
$index = Get-Content -Raw -Encoding utf8 -LiteralPath "$PSScriptRoot/../data/production_index.json" | ConvertFrom-Json -AsHashtable
if ($index.schema -ne 1) { throw 'Unsupported production schema' }
$lines = $index.lines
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
if ($dispatch.Count -ne [int]($Case -in 'Full','Freight')) { throw 'Unexpected dispatch registration' }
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
. (Join-Path $PSScriptRoot 'campaign_production.ps1')
if ($Case -eq 'Freight') { & (Join-Path $PSScriptRoot 'freight_case.ps1') -Side Server; return }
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

# Save and reopen at the start and after both construction orders. Use a
# different archive and two fresh working directories for each checkpoint.
function Open-CampaignCheckpoint([string]$name) {
    if ((Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$' -or $name -notin 'initial','expanded') {
        throw 'Unexpected archive context'
    }
    if (!$main::GameScreen) {
        $screen = (Get-TestType GameScreen).GetConstructors($instance)[0].Invoke(@())
        $main.GetField('GameScreen',$static).SetValue($null,$screen)
    }

    $saveRoot = (New-Item -ItemType Directory -Path "$game/Data/Saves/$name").FullName
    $targetPath = (Get-TestType CampaignDataPath).GetMethod('CreateRegular',$static).Invoke(
        $null,@([string](Join-Path $saveRoot 'matrix.save')))
    $saveUtil = Get-TestType SaveUtil
    $saveCfg = $configField.GetValue($null)
    $saveCfg.SavePath = $saveRoot
    $configField.SetValue($null,$saveCfg)
    $scratch = [IO.Path]::GetFullPath($saveUtil::TempPath)
    if ($scratch -ne (Join-Path $saveRoot 'temp_server')) { throw 'Unexpected archive scratch folder' }
    if ($targetPath.SavePath -ne (Join-Path $saveRoot 'matrix.save')) { throw 'Unexpected archive path' }
    $saveUtil::SaveGame($targetPath,$false)
    if (!(Test-Path -LiteralPath $targetPath.SavePath -PathType Leaf)) { throw 'SaveGame did not write an archive' }
    $contents = @($saveUtil::EnumerateContainedFiles($targetPath.SavePath))
    if ('gamesession.xml' -notin $contents -or 'Dugong.sub' -notin $contents) { throw 'Incomplete campaign archive' }

    # Open into a second, empty directory. A stale session XML cannot pass.
    $readRoot = (New-Item -Type Directory -Path (Join-Path $saveRoot 'reopen')).FullName
    $saveCfg.SavePath = $readRoot
    $configField.SetValue($null,$saveCfg)
    if ([IO.Path]::GetFullPath($saveUtil::TempPath) -ne (Join-Path $readRoot 'temp_server')) { throw 'Unexpected archive extraction folder' }
    $saveUtil::LoadGame($targetPath)
    $restoredSession = $main::GameSession
    $restoredCampaign = $restoredSession.Campaign
    if (!$restoredSession -or $restoredSession -eq $session -or
        [IO.Path]::GetDirectoryName($restoredSession.SubmarineInfo.FilePath) -ne (Join-Path $readRoot 'temp_server') -or
        $restoredSession.SubmarineInfo.Name -ne 'Dugong' -or
        $restoredCampaign.Map.Locations.Count -ne $map.Locations.Count -or
        !$restoredCampaign.Map.CurrentLocation.Discovered -or
        $restoredCampaign.Map.CurrentLocation.Type.Identifier.Value -ne 'PlayerOutpost') {
        throw 'Wrong session, submarine, map or ownership after LoadGame'
    }
    return $restoredSession
}

# Verify save and message handling before the in-world fixture changes the station.
& (Join-Path $PSScriptRoot 'persistence_case.ps1')
. (Join-Path $PSScriptRoot 'station_case.ps1')
& (Join-Path $PSScriptRoot 'dispatch_case.ps1') -Carrier $worker
& (Join-Path $PSScriptRoot 'swap_case.ps1')
