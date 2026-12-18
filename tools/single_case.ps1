#Requires -Version 7.2
# HH-01, HH-04, HH-07. Only run inside single_native.ps1.
param(
    [Parameter(Mandatory)][string]$Fixture
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$game = (Resolve-Path -LiteralPath $Fixture).Path
if ((Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$') { throw 'Expected temporary fixture' }
$index = Get-Content -Raw -Encoding utf8 -LiteralPath "$PSScriptRoot/../data/production_index.json" | ConvertFrom-Json -AsHashtable
if ($index.schema -ne 1) { throw 'Unsupported production schema' }
$lines = $index.lines
$partIds = @($index.recipes.Keys | Where-Object { $index.recipes[$_].kind -eq 'part' })


[Environment]::CurrentDirectory = $game
Set-Location -LiteralPath $game
$null = [Reflection.Assembly]::LoadFrom("$game/XNATypes.dll")
$physics = [Reflection.Assembly]::LoadFrom("$game/Farseer.NetStandard.dll")
$null = [Reflection.Assembly]::LoadFrom("$game/MonoGame.Framework.Windows.NetStandard.dll")
$base = [Reflection.Assembly]::LoadFrom("$game/Barotrauma.dll")
$static = [Reflection.BindingFlags]'Static,Public,NonPublic'
$instance = [Reflection.BindingFlags]'Instance,Public,NonPublic'
function Get-TestType([string]$name) { $base.GetType("Barotrauma.$name",$true) }
$main = Get-TestType GameMain
$worldType = $physics.GetType('FarseerPhysics.Dynamics.World')
$main.GetProperty("World",$static).SetValue($null,[Activator]::CreateInstance($worldType))
$main.GetProperty("MainThread",$static).SetValue($null,[Threading.Thread]::CurrentThread)
# Provide the game graphics service and native content manager, without starting
# a game window, audio device, platform services or network. All objects are local.
$pr=[Microsoft.Xna.Framework.Graphics.PresentationParameters]::new()
$adapter=[Microsoft.Xna.Framework.Graphics.GraphicsAdapter]::DefaultAdapter
$device = [Microsoft.Xna.Framework.Graphics.GraphicsDevice]::new($adapter,'HiDef',$pr)
(Get-TestType TextureLoader).GetMethod('Init',$static).Invoke($null,@($device,$false))
$main.GetProperty('GraphicsWidth',$static).SetValue($null,1280)
$main.GetProperty('GraphicsHeight',$static).SetValue($null,720)

$inst = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($main)
[GC]::SuppressFinalize($inst)
$main.GetProperty('Instance',$static).SetValue($null,$inst)
$graphicsManager=[System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject([Microsoft.Xna.Framework.GraphicsDeviceManager])
[GC]::SuppressFinalize($graphicsManager)
$graphicsManager.GetType().GetField('_graphicsDevice',$instance).SetValue($graphicsManager,$device)
$main.GetProperty('GraphicsDeviceManager',$static).SetValue($null,$graphicsManager)
[Microsoft.Xna.Framework.Game].GetField('_graphicsDeviceService',$instance).SetValue($inst,$graphicsManager)
$audio = [System.Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject((Get-TestType Sounds.SoundManager))
[GC]::SuppressFinalize($audio)
$audio.GetType().GetProperty('Disabled',$instance).SetValue($audio,$true)
$main.GetField('SoundManager',$static).SetValue($null,$audio)
$services=[Microsoft.Xna.Framework.GameServiceContainer]::new()
$services.AddService([Microsoft.Xna.Framework.Graphics.IGraphicsDeviceService],$graphicsManager)
[Microsoft.Xna.Framework.Game].GetField('_services',$instance).SetValue($inst,$services)
$cm=[Microsoft.Xna.Framework.Content.ContentManager]::new($services,"$game/Content")
[Microsoft.Xna.Framework.Game].GetField('_content',$instance).SetValue($inst,$cm)
$settings = Get-TestType GameSettings
$configField = $settings.GetField('currentConfig',$static)
$cfg = $configField.FieldType.GetMethod('GetDefault',$static).Invoke($null,@())
$lng = (Get-TestType LanguageIdentifier).GetConstructors($instance)[0].GetParameters()[0].ParameterType.GetConstructors($instance)[0].Invoke(@('English'))
$cfg.Language=(Get-TestType LanguageIdentifier).GetConstructors($instance)[0].Invoke(@($lng))
$cfg.SavePath = (Resolve-Path -LiteralPath "$game/Data/Saves").Path
$configField.SetValue($null,$cfg)
$manager = Get-TestType ContentPackageManager
$enabled = Get-TestType 'ContentPackageManager+EnabledPackages'
$lp = $manager.GetField('LocalPackages',$static).GetValue($null)
$lp.Refresh()
$type = Get-TestType RegularPackage
(Get-TestType CoreEntityPrefab).GetMethod("InitCorePrefabs",$static).Invoke($null,@())
(Get-TestType GameModePreset).GetMethod("Init",$static).Invoke($null,@())
$manager.GetMethod('LoadVanillaFileList',$static).Invoke($null,@())
$vanilla = $manager::VanillaCorePackage
"Vanilla: $($vanilla.Name)"
$enabled.GetMethod("SetCore",$static).Invoke($null,(,$vanilla))
"Core loaded: $($enabled::Core.Name)"
# Deliberately request an unsorted list to exercise dependency ordering.
$paths = @('DLC/Home & Harbor','LocalMods/TSM','LocalMods/LuaCsForBarotrauma','LocalMods/TSMHomeHarbor')
$packages = [Array]::CreateInstance($type,$paths.Count)
for ($i = 0; $i -lt $paths.Count; $i++) {
    $f = $paths[$i]+'/filelist.xml'
    $package = $type.GetConstructors($instance)[0].Invoke(@([xml.linq.xdocument]::Load($f), $f))
    "Package: $($package.Name) files=$(@($package.AllFiles).Count) fatal=$($package.FatalLoadErrors.Length)"
    if ($package.FatalLoadErrors.Count) { throw "Malformed package: $f" }
    $packages.SetValue($package.psobject.BaseObject,$i)
}
$method = $enabled.GetMethod('TryReOrderPackagesToMatchDependencies',$static)
$list = [Activator]::CreateInstance($method.GetParameters()[0].ParameterType)
$list.AddRange($packages)
$sorted = $method.Invoke($null,(,$list))
if (!$sorted) { throw 'Automatic mod ordering failed' }
$packages = $list.ToArray()
"Requested: "+($packages.Name -join ', ')
$enabled.GetMethod('SetRegular',$static).Invoke($null,(,$packages))
"Active: "+($enabled::Regular.Name -join ', ')
$items = (Get-TestType ItemPrefab)::Prefabs

$failed = @($enabled::FailedRegular)
$added = @($items | Where-Object { $_.Identifier.Value -like 'tsmhh_*' })
"Active items $(@($items).Count), add-on $($added.Count), failed packages $($failed.Count)"
if ($failed.Count -or @($enabled::Regular).Count -ne $paths.Count) { throw 'Package load failed' }
if ($added.Count -ne (2 * $lines.Count + 6 + $partIds.Count)) { throw 'Incorrect number of add-on items' }

# Create an actual SinglePlayerCampaign, no round or menu interaction.
(Get-TestType SubmarineInfo).GetMethod('RefreshSavedSubs',$static).Invoke($null,@())
(Get-TestType Screen).GetMethod('SelectNull',$static).Invoke($null,@())
$mode = (Get-TestType GameModePreset).GetField('SinglePlayerCampaign',$static).GetValue($null)
$sub = (Get-TestType SubmarineInfo).GetConstructors($instance).Where({ $_.GetParameters().Length -eq 5 })[0].Invoke(@('Content/Submarines/Dugong.sub',$null,$null,$true,$false))
$settings = (Get-TestType CampaignSettings).GetConstructors($instance).Where({ $_.GetParameters().Length -eq 0 })[0].Invoke(@())
$targetPath = (Get-TestType CampaignDataPath).GetMethod("CreateRegular",$static).Invoke($null,@([string](Join-Path $game 'Data/Saves/matrix.save')))
$play = (Get-TestType GameSession).GetConstructors($instance).Where({ $_.GetParameters().Length -eq 7 })[0]
$seed = "Harbor033"
$identifiers = [Array]::CreateInstance($play.GetParameters()[5].ParameterType.GetGenericArguments()[0],0)
$session = $play.Invoke(@($sub,$targetPath,$mode,$settings,$seed,$identifiers,$null))
$campaign = $session.Campaign
if ($campaign.GetType().Name -ne 'SinglePlayerCampaign' -or !$campaign.Map.Locations.Count) { throw 'No singleplayer map' }
"Campaign: $($campaign.GetType().Name) $($session.SubmarineInfo.Name) $($campaign.Bank.Balance)"
$map = $campaign.Map
"Map: $($map.Locations.Count) locations, seed $seed"
$dlc = [AppDomain]::CurrentDomain.GetAssemblies() | Where-Object FullName -like 'HomeAndHarborClient,*'
. (Join-Path $PSScriptRoot 'campaign_production.ps1')

[IO.File]::WriteAllText((Join-Path $game 'Data/single-passed.txt'),'singleplayer-ok')
