#Requires -Version 7.2
$ErrorActionPreference = 'Stop'
Add-Type -Path "$PSScriptRoot/../package/CSharp/Shared/Freight.cs", "$PSScriptRoot/../tests/FreightChecks.cs"
[TsmHarbor.Tests.Checks]::Run()
