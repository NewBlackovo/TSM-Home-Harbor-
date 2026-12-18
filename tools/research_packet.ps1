#Requires -Version 7.2
# HH-06. One fresh client decoder per attempt. Exchange only local test buffers.
param(
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][ValidateSet('Request','Snapshot')][string]$Phase,
    [int]$ExpectedProgress
)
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

if ($Phase -eq 'Request') {
    $request = $plugin.GetType('HomeAndHarbor.ResearchManager+ClientSetActiveResearchNetworkData',$true)
    $ctor = $request.GetConstructors($instance)[0]
    $id = $ctor.GetParameters()[0].ParameterType.GetConstructors($instance)[0].Invoke(@('mining'))
    $buffer = [Activator]::CreateInstance($rwType)
    $netType.GetMethod('Write',$instance).Invoke($ctor.Invoke(@($id)),@($buffer))
    if (!$buffer.LengthBytes -or $buffer.LengthBits % 8) { throw 'Invalid research request' }
    [IO.File]::WriteAllBytes("$game/Data/Saves/request.bin",[byte[]]$buffer.Buffer[0..($buffer.LengthBytes-1)])
    return
}

$packetType = $plugin.GetType('HomeAndHarbor.ResearchManager+SyncResearchNetworkData',$true)
$data = [IO.File]::ReadAllBytes((Join-Path $game 'Data/Saves/sync.bin'))
$readCtor = $rwType.GetConstructors($instance).Where({ $_.GetParameters().Length -eq 4 })[0]
$buffer = $readCtor.Invoke(@($data,0,($data.Length*8),$false))
$wire = $netType.GetMethod('Read',$static).MakeGenericMethod($packetType).Invoke($null,@($buffer))

if ($buffer.BitPosition -ne $buffer.LengthBits) { throw 'Trailing snapshot bytes' }
$lines = Get-Content -Raw -LiteralPath "$PSScriptRoot/../data/industry.json" | ConvertFrom-Json
$expected = @{ outpostessentials=1; powergrid=2; engineering=4; mining=$ExpectedProgress }
foreach ($line in $lines) { $expected.Add('tsmhh_' + $line.key, $line.points) }
$seen = @{}
foreach ($row in $wire.ResearchData) {
    $id = $row.TechnologyIdentifier.Value
    $seen.Add($id, $row.Progress)
    if ($row.IsActiveResearch -ne ($id -eq 'mining')) { throw "Unexpected active research: $id" }
}
foreach ($id in $expected.Keys) {
    if (!$seen.ContainsKey($id) -or $seen[$id] -ne $expected[$id]) { throw "Progress mismatch: $id" }
}
"Client decoded $($seen.Count) entries, mining progress $ExpectedProgress"
