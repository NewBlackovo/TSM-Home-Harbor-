#Requires -Version 7.2
# HH-04, HH-06, HH-07, HH-09, HH-12. Invoke from campaign_case.ps1 only.
$ErrorActionPreference = 'Stop'
if (!$session -or $main::GameSession -ne $session -or
    (Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$') { throw 'Expected an isolated campaign' }
$previousConfig = $configField.GetValue($null)
$previousWorld = $main::World
$previousScreen = $main::GameScreen
$previousVoip = $server.VoipServer
$roster = $server.GetType().GetField('connectedClients',$instance).GetValue($server)
if ($roster.Count) { throw 'Expected an empty test roster' }
try {
    # Restore the component keys normally provided by real placed items.
    # The campaign fixture constructs generators without a parent component.
    $genNames = 'outpostmanagerworkstation','tsmhh_room_research','op_researchterminal','tsmhh_packingbench','tsmhh_outfit_bench','tsmhh_armor_insert','tsmhh_forming_bench'
    $generators = @($starter,$desk,$advanced,$packer,$bench,$insert,$former)
    for ($i = 0; $i -lt $generators.Count; $i++) {
        $gen = $generators[$i]
        $generatorType.GetProperty('ItemPrefabIdentifier',$instance).SetValue($gen,$ids[$genNames[$i]])
        $generatorType.GetProperty('ItemComponentName',$instance).SetValue($gen,'WorkstationComponent')
        $generatorType.GetProperty('ItemComponentIndex',$instance).SetValue($gen,0)
    }

    if (!$main::GameScreen) {
        $screen = (Get-TestType GameScreen).GetConstructors($instance)[0].Invoke(@())
        $main.GetField('GameScreen',$static).SetValue($null,$screen)
    }

    $saveRoot = (Resolve-Path -LiteralPath "$game/Data/Saves").Path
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
    $restoredMap = $restoredCampaign.Map
    $restoredPair = @($restoredCampaign,$null)
    if (!$getResearch.Invoke($null,$restoredPair)) { throw 'Missing restored research manager' }
    $restoredResearch = $restoredPair[1]
    foreach ($key in @('powergrid','engineering') + @($lines | ForEach-Object { 'tsmhh_' + $_.key })) {
        if (!$restoredResearch.IsFinished($technologies[$key])) { throw "Archive lost research: $key" }
    }
    $restoredSite = $getSite.Invoke($null,@($restoredMap.CurrentLocation))
    $restoredOther = $getSite.Invoke($null,@($restoredMap.Locations[$map.Locations.IndexOf($otherLocation)]))
    $restoredGoods = $funds.GetValue($restoredSite.ResourceManager)[$keys['workstation_goods']]
    $restoredPeer = $funds.GetValue($restoredOther.ResourceManager)[$keys['workstation_goods']]
    Assert-Inventory $restoredGoods $restoredPeer

    $readGenerators = @{}
    foreach ($g in $restoredSite.ResourceGenerators) {
        if ($g.ItemPrefabIdentifier.Value -in $genNames) { $readGenerators.Add($g.ItemPrefabIdentifier.Value, $g) }
    }
    for ($i = 0; $i -lt $generators.Count; $i++) {
        $copy = $readGenerators[$genNames[$i]]
        $original = $generators[$i]
        if (!$copy -or $copy.IsActive -ne $original.IsActive -or
            $copy.ConvertedItemsList.Count -ne $original.ConvertedItemsList.Count -or
            !$copy.UnlockResearchTiers.SetEquals($original.UnlockResearchTiers)) {
            throw "Lost generator settings for $($genNames[$i])"
        }
    }
    $readPack = $readGenerators['tsmhh_packingbench']
    $readBench = $readGenerators['tsmhh_outfit_bench']
    $readMine = $funds.GetValue($restoredSite.ResourceManager)[$keys['goods_mining']]
    function Invoke-SavedTick($generator) {
        $shared.Clear()
        $null = $tick.Invoke($generator,@($restoredSite,$shared))
    }
    # Short by one supply lot: do not partially debit the other ingredients.
    $readBay = $readGenerators['tsmhh_armor_insert']
    Invoke-SavedTick $readBay
    Assert-Inventory $restoredGoods $restoredPeer
    $readMine.Modify($steel,[single]12)
    $readMine.Modify($plastic,[single]6)
    Invoke-SavedTick $readPack
    Invoke-SavedTick $readBay
    if ($restoredGoods.CountItems($vest) -ne 1 -or $restoredGoods.CountItems($lot) -or
        $restoredGoods.CountItems($blank) -ne 1 -or $restoredGoods.CountItems($fabric) -ne 1) {
        throw 'Three-input bay project did not resume after LoadGame'
    }
    1..5 | ForEach-Object { Invoke-SavedTick $readPack }
    # Only the last selected forming recipe should still be enabled.
    Invoke-SavedTick $readGenerators['tsmhh_forming_bench']
    if ($restoredGoods.CountItems($blank) -ne 1 -or $restoredGoods.CountItems($fabric) -ne 3) {
        throw 'Intermediate project selection did not survive LoadGame'
    }
    Invoke-SavedTick $readBench
    if ($restoredGoods.CountItems($lot) -ne 3 -or $restoredGoods.CountItems($backpack) -ne 1 -or
        $readMine.CountItems($steel) -or $readMine.CountItems($plastic)) { throw 'Post-load cap or production failed' }
    $restoredGoods.Modify($backpack,[single]-1)
    Invoke-SavedTick $readBench
    if ($restoredGoods.CountItems($lot) -ne 0 -or $restoredGoods.CountItems($backpack) -ne 1 -or
        $restoredPeer.CountItems($lot) -ne 4) { throw 'Post-load refill or isolation failed' }
    "Campaign archive, $($lines.Count + 2) technologies, two sites, restored intermediates and three-input assembly passed"

    # Build two server-side Client records. Each needs a queue registry but
    # no server peer, real player or open socket. Do not set an owner connection.
    $voipType = Get-TestType Networking.VoipServer
    $voip = $voipType.GetConstructors($instance)[0].Invoke((,$null))
    $server.GetType().GetProperty('VoipServer',$instance).SetValue($server,$voip)
    $clientType = Get-TestType Networking.Client
    $pipeCtor = (Get-TestType Networking.PipeConnection).GetConstructors($instance)[0]
    $permissionType = Get-TestType Networking.ClientPermissions
    $perm = [Enum]::Parse($permissionType,'ManageCampaign')
    function New-TestPeer([string]$name,[byte]$id) {
        $client = $clientType.GetConstructors($instance)[0].Invoke(@($name,$id))
        $pipe = $pipeCtor.Invoke((,$null))
        $clientType.GetProperty('Connection',$instance).SetValue($client,$pipe)
        return $client
    }
    $managerPeer = New-TestPeer 'Staff' 1
    $guestPeer = New-TestPeer 'Guest' 2
    $managerPeer.GivePermission($perm)
    $roster.Add($managerPeer)
    $roster.Add($guestPeer)
    $allowed = $builder.GetMethod('AllowedToManageOutpost',$static)

    if (!$allowed.Invoke($null,@($managerPeer)) -or $allowed.Invoke($null,@($guestPeer))) {
        throw 'Outpost management permission mismatch'
    }
    & (Join-Path $PSScriptRoot 'research_sync_case.ps1')
} finally {
    foreach ($peer in $roster) { $peer.Dispose() }
    $roster.Clear()
    $server.GetType().GetProperty('VoipServer',$instance).SetValue($server,$previousVoip)
    $main.GetField('GameSession',$static).SetValue($null,$session)
    $main.GetField('GameScreen',$static).SetValue($null,$previousScreen)
    $main.GetProperty('World',$static).SetValue($null,$previousWorld)
    $configField.SetValue($null,$previousConfig)
}
