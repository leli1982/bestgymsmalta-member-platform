#Requires -Version 5.1
# Intended stable root entry point; the current installed bootstrap is not changed.
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'ReleaseResolver.ps1')
Assert-R17VersionedRuntime
$root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST'
if($PSScriptRoot -cne $root -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-19' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0){throw 'Invalid worker dispatch identity.'}
$release=Resolve-R17VersionedWorker $root
& (Join-Path $release.directory 'PersistentHandoffWorker.ps1')
