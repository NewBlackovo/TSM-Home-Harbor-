#Requires -Version 7.2
# HH-01, HH-02, HH-04, HH-07, HH-09, HH-10, HH-11, HH-12, HH-13
# Copy only test inputs. GameServer can create settings even without Start().
[CmdletBinding(DefaultParameterSetName='Server')]
param(
    [Parameter(Mandatory)][string]$Game,
    [Parameter(Mandatory)][string]$Tsm,
    [Parameter(Mandatory)][string]$LuaCs,
    [Parameter(ParameterSetName='Server')][switch]$Matrix,
    [string]$OperationsLuaCs,
    [Parameter(ParameterSetName='Client', Mandatory)][switch]$SinglePlayer
)
$ErrorActionPreference = 'Stop'
$source = (Resolve-Path -LiteralPath $Game).Path
$dlc = [Xml.Linq.XElement]::Load((Join-Path $source 'DLC/Home & Harbor/filelist.xml'))
$vanilla = [Xml.Linq.XElement]::Load((Join-Path $source 'Content/ContentPackages/Vanilla.xml'))
if (!$dlc.Attribute('gameversion') -or $dlc.Attribute('gameversion').Value -ne $vanilla.Attribute('gameversion').Value) {
    throw 'Use a matching game and DLC build for the campaign tests'
}
$root = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'tsmhh-' + [guid]::NewGuid().ToString('N')
$fixture = (New-Item -ItemType Directory -Path (Join-Path $root $name)).FullName
try {
    foreach ($dir in 'LocalMods','Data','Data/Saves','Submarines/Downloaded','DLC') {
        $null = New-Item -ItemType Directory -Path (Join-Path $fixture $dir) -Force
    }
    Get-ChildItem -LiteralPath $source -File | Where-Object Extension -in '.dll','.json' |
        Copy-Item -Destination $fixture
    foreach ($entry in 'Content','x64','DLC/Home & Harbor','Data/DLCCoverArt',
        'Data/campaignsettings.xml','Data/dlc_catalog.xml','Data/forbiddenwordlist.txt',
        'Data/karmasettings.xml','Data/languageoptions.xml','Data/permissionpresets.xml',
        'Data/permissionpresets_player.xml','Data/PublicKey.dat') {
        Copy-Item -LiteralPath (Join-Path $source $entry) -Destination (Join-Path $fixture $entry) -Recurse
    }
    Copy-Item -LiteralPath $Tsm -Destination "$fixture/LocalMods/TSM" -Recurse
    Copy-Item -LiteralPath $LuaCs -Destination "$fixture/LocalMods/LuaCsForBarotrauma" -Recurse
    Copy-Item -LiteralPath "$PSScriptRoot/../package" -Destination "$fixture/LocalMods/TSMHomeHarbor" -Recurse
    if ($OperationsLuaCs) {
        $assemblyDir=New-Item -ItemType Directory -Path (Join-Path $fixture 'Freight')
        & "$PSScriptRoot/compile_operations.ps1" -Game $source -LuaCs $OperationsLuaCs -OutputDirectory $assemblyDir.FullName
    }
    if ($SinglePlayer) {
        & (Join-Path $PSScriptRoot 'single_native.ps1') -Fixture $fixture
        return
    }
    $cases = if ($Matrix) { 'Control','NoDlc','NoTsm','Neither','Full' } else { 'Full' }
    if ($OperationsLuaCs) { $cases = @($cases) + 'Freight' }
    foreach ($case in $cases) {
        # Each package list needs a fresh process with no registered plugins.
        & pwsh -NoProfile -File "$PSScriptRoot/campaign_case.ps1" -Fixture $fixture -Case $case
        if ($LASTEXITCODE) { throw "Campaign test failed ($case)" }
    }
} finally {
    $actual = Get-Item -LiteralPath $fixture -Force
    if ($actual.Parent.FullName -ne [IO.Path]::TrimEndingDirectorySeparator($root) -or
        $actual.Name -ne $name -or ($actual.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Unexpected test directory. Skipping cleanup.'
    }
    Remove-Item -LiteralPath $actual.FullName -Recurse -Force
}
