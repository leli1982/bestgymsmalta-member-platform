#Requires -Version 5.1
# Intended stable UI entry point; the current installed URI is not changed.
param([Parameter(Mandatory=$true,Position=0)][string]$LaunchUri)
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'ReleaseResolver.ps1')
Assert-R17VersionedRuntime
$expected=Join-Path (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST') 'UI'
if($PSScriptRoot -cne $expected -or $LaunchUri -cnotmatch '^bgm-hu20-r17-test://handoff/[0-9a-f]{64}$'){exit 2}
$release=Resolve-R17VersionedUI $expected
& (Join-Path $release.directory 'Client.ps1') $LaunchUri
