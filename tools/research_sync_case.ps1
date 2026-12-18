#Requires -Version 7.2
# HH-06. Exercise native client encoders, server permission checks and full
# snapshots through isolated process pipes. No Steam, lobby or transport stack.
$netType = Get-TestType INetSerializableStruct
$rwType = Get-TestType Networking.ReadWriteMessage
$requestType = Get-DlcType 'ResearchManager+ClientSetActiveResearchNetworkData'
$readCtor = $rwType.GetConstructors($instance).Where({ $_.GetParameters().Length -eq 4 })[0]
$changeResearch = $rmType.GetMethod('OnClientRequestSetActiveResearch',$static)
$syncType = Get-DlcType 'ResearchManager+SyncResearchNetworkData'

function Start-ResearchPeer {
    $start = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    foreach ($arg in '-NoProfile','-NonInteractive','-File',"$PSScriptRoot/research_packet.ps1",'-Fixture',$game) {
        $start.ArgumentList.Add($arg)
    }
    return [Diagnostics.Process]::Start($start)
}
function Stop-ResearchPeer($process) {
    if (!$process) { return }
    try {
        $process.StandardInput.Close()
        if (!$process.WaitForExit(15000)) {
            $process.Kill()
            throw 'Research test helper did not stop on EOF'
        }
        if ($process.ExitCode) { throw "Research helper exited with $($process.ExitCode)" }
    } finally {
        $process.Dispose()
    }
}
function Receive-ResearchReply($process) {
    $line = $process.StandardOutput.ReadLineAsync()
    if (!$line.Wait(15000) -or !$line.Result) { throw 'No reply from research helper' }
    return $line.Result
}
function Invoke-ResearchRequest($process,$peer,[string]$technology) {
    if (!$roster.Contains($peer)) { throw 'Request from a disconnected fixture' }
    $process.StandardInput.WriteLine($technology)
    $bytes = [Convert]::FromBase64String((Receive-ResearchReply $process))
    $buffer = $readCtor.Invoke(@($bytes,0,($bytes.Length*8),$false))
    $request = $netType.GetMethod('Read',$static).MakeGenericMethod($requestType).Invoke($null,@($buffer))
    if ($buffer.BitPosition -ne $buffer.LengthBits -or $request.Identifier.Value -ne $technology) {
        throw 'Unexpected research request payload'
    }
    $changeResearch.Invoke($null,@($request,$peer))
}
function Assert-ResearchSnapshot($peers,[string]$expected) {
    $payload = $syncType.GetConstructors($instance)[0].Invoke(@($restoredResearch.CurrentResearches,$restoredResearch.ActiveResearch))
    $buffer = [Activator]::CreateInstance($rwType)
    $netType.GetMethod('Write',$instance).Invoke($payload,@($buffer))
    if (!$buffer.LengthBytes -or $buffer.LengthBits % 8) { throw 'Invalid research snapshot' }
    $frame = [Convert]::ToBase64String($buffer.Buffer,0,$buffer.LengthBytes)
    foreach ($process in $peers) { $process.StandardInput.WriteLine($frame) }
    foreach ($process in $peers) {
        $reply = Receive-ResearchReply $process
        if ($reply -ne $expected) { throw "Snapshot mismatch: $reply (expected $expected)" }
    }
    "Research decoders $($peers.Count), active/progress/mining/total = $expected"
}

$first = $second = $null
try {
    $first = Start-ResearchPeer
    $second = Start-ResearchPeer
    if ($restoredResearch.ActiveResearch) { throw 'Unexpected active research after archive load' }
    Invoke-ResearchRequest $second $guestPeer 'mining'
    if ($restoredResearch.ActiveResearch) { throw 'Guest bypassed campaign permissions' }
    Invoke-ResearchRequest $first $managerPeer 'mining'
    $count = $lines.Count + 4
    Assert-ResearchSnapshot @($first,$second) "mining 0 0 $count"

    # Terminate the guest decoder, dispose its server-side record, advance
    # while absent and reconnect a fresh decoder with no cached research.
    $null = $roster.Remove($guestPeer)
    $guestPeer.Dispose()
    $retired = $second
    $second = $null
    Stop-ResearchPeer $retired
    Invoke-SavedTick $readGenerators['tsmhh_room_research']
    Assert-ResearchSnapshot @($first) "mining 1 1 $count"
    $returning = New-TestPeer 'Guest' 3
    $roster.Add($returning)
    $second = Start-ResearchPeer
    Invoke-ResearchRequest $second $returning 'basicfarming'
    Assert-ResearchSnapshot @($first,$second) "mining 1 1 $count"

    # Ensure permission changes are checked on the next action.
    $returning.GivePermission($perm)
    $managerPeer.RemovePermission($perm)
    if (!$allowed.Invoke($null,@($returning)) -or $allowed.Invoke($null,@($managerPeer))) {
        throw 'Outpost permissions did not follow the handoff'
    }
    Invoke-ResearchRequest $first $managerPeer 'basicfarming'
    Assert-ResearchSnapshot @($first,$second) "mining 1 1 $count"
    Invoke-ResearchRequest $second $returning 'basicfarming'
    Assert-ResearchSnapshot @($first,$second) "basicfarming 0 1 $($count + 1)"
    'Dual local decoders, disconnect/rejoin, handoff and snapshot recovery passed (no game network).'
} finally {
    try { Stop-ResearchPeer $first } finally { Stop-ResearchPeer $second }
}
