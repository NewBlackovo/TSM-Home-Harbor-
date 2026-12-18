#Requires -Version 7.2
# HH-01, HH-04, HH-07. Invoke via campaign_native.ps1 -SinglePlayer on Windows.
param([Parameter(Mandatory)][string]$Fixture)
$ErrorActionPreference = 'Stop'
if ((Split-Path $Fixture -Leaf) -notmatch '^tsmhh-[0-9a-f]{32}$') { throw 'Expected temporary fixture' }
# Native graphics cleanup can wait for a message loop that the fixture
# never starts. Bound the worker's lifetime and require its final assertion.
$start = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
$start.UseShellExecute = $false
$start.RedirectStandardOutput = $true
$start.RedirectStandardError = $true
$start.StandardOutputEncoding = [Text.Encoding]::UTF8
$start.StandardErrorEncoding = [Text.Encoding]::UTF8
$start.CreateNoWindow = $true
$start.WindowStyle = [Diagnostics.ProcessWindowStyle]::Hidden
foreach ($arg in '-NoProfile','-NonInteractive','-File',"$PSScriptRoot/single_case.ps1",'-Fixture',$fixture) {
    $start.ArgumentList.Add($arg)
}
$child = [Diagnostics.Process]::Start($start)
$stdout = $child.StandardOutput.ReadToEndAsync()
$stderr = $child.StandardError.ReadToEndAsync()
$marker = Join-Path $fixture 'Data/single-passed.txt'
$limit = [DateTime]::UtcNow.AddMinutes(3)
try {
    while (!$child.WaitForExit(250) -and !(Test-Path -LiteralPath $marker)) {
        if ([DateTime]::UtcNow -gt $limit) { throw 'Client fixture timeout' }
    }
    if (!(Test-Path -LiteralPath $marker) -or [IO.File]::ReadAllText($marker) -ne 'singleplayer-ok') {
        throw 'Singleplayer checks failed'
    }
    'Native SinglePlayerCampaign checks passed (no live round)'
} finally {
    if (!$child.WaitForExit(3000)) { $child.Kill(); $child.WaitForExit() }
    $stdout.GetAwaiter().GetResult()
    $err = $stderr.GetAwaiter().GetResult()
    if ($err) { Write-Warning $err }
    $child.Dispose()
}
