#Requires -Version 7.2
# HH-06. Each process holds a distinct client assembly. The test harness uses
# redirected stdio for transport, never a game login or a public listener.
param([Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference = 'Stop'
$game = (Resolve-Path -LiteralPath $Fixture).Path
if ((Split-Path $game -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$') { throw 'Expected temporary fixture' }
[Environment]::CurrentDirectory = $game
Set-Location -LiteralPath $game
$null = [Reflection.Assembly]::LoadFrom("$game/XNATypes.dll")
$null = [Reflection.Assembly]::LoadFrom("$game/MonoGame.Framework.Windows.NetStandard.dll")
$client = [Reflection.Assembly]::LoadFrom("$game/Barotrauma.dll")
$plugin = [Reflection.Assembly]::LoadFrom("$game/DLC/Home & Harbor/Windows/net8.0/HomeAndHarborClient.dll")
$instance = [Reflection.BindingFlags]'Public,NonPublic,Instance'
$static = [Reflection.BindingFlags]'Public,NonPublic,Static'
$netType = $client.GetType('Barotrauma.INetSerializableStruct',$true)
$rwType = $client.GetType('Barotrauma.Networking.ReadWriteMessage',$true)

$request = $plugin.GetType('HomeAndHarbor.ResearchManager+ClientSetActiveResearchNetworkData',$true)
$ctor = $request.GetConstructors($instance)[0]
$packetType = $plugin.GetType('HomeAndHarbor.ResearchManager+SyncResearchNetworkData',$true)
$readCtor = $rwType.GetConstructors($instance).Where({ $_.GetParameters().Length -eq 4 })[0]
$lines = (Get-Content -Raw -LiteralPath "$PSScriptRoot/../data/production_index.json" | ConvertFrom-Json).lines
$expected = @{ outpostessentials=1; powergrid=2; engineering=4 }
foreach ($line in $lines) { $expected.Add('tsmhh_' + $line.key, $line.points) }

while ($null -ne ($command = [Console]::ReadLine())) {
    if ($command -in 'mining','basicfarming') {
        $id = $ctor.GetParameters()[0].ParameterType.GetConstructors($instance)[0].Invoke(@($command))
        $buffer = [Activator]::CreateInstance($rwType)
        $netType.GetMethod('Write',$instance).Invoke($ctor.Invoke(@($id)),@($buffer))
        if (!$buffer.LengthBytes -or $buffer.LengthBits % 8) { throw 'Invalid research request' }
        [Console]::WriteLine([Convert]::ToBase64String($buffer.Buffer,0,$buffer.LengthBytes))
        continue
    }
    $data = [Convert]::FromBase64String($command)
    $buffer = $readCtor.Invoke(@($data,0,($data.Length*8),$false))
    $wire = $netType.GetMethod('Read',$static).MakeGenericMethod($packetType).Invoke($null,@($buffer))
    if ($buffer.BitPosition -ne $buffer.LengthBits) { throw 'Trailing snapshot bytes' }
    $seen = @{}
    $active = $null
    foreach ($row in $wire.ResearchData) {
        $id = $row.TechnologyIdentifier.Value
        $seen.Add($id, $row.Progress)
        if ($row.IsActiveResearch) {
            if ($active) { throw 'Multiple active research entries' }
            $active = $id
        }
    }
    foreach ($id in $expected.Keys) {
        if (!$seen.ContainsKey($id) -or $seen[$id] -ne $expected[$id]) { throw "Progress mismatch: $id" }
    }
    if (!$active -or !$seen.ContainsKey('mining')) { throw 'No active test research' }
    [Console]::WriteLine("$active $($seen[$active]) $($seen['mining']) $($seen.Count)")
}
