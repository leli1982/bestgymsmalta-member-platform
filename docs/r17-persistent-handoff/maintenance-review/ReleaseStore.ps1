#Requires -Version 5.1
# R17 future installer code-store component. Review only: no installed root, task,
# registry, credentials, State, SDK, reader, network or attendance access.
# Runtime integration stays locked. Test only in explicitly created fixture root.
Set-StrictMode -Version Latest
function Assert-R17ReleaseStoreRuntime {throw 'Release store runtime integration remains locked.'}
$script:R17CodePaths=@('Transport.ps1','Startup.ps1','Preview.ps1','Provisioning.ps1','Vault.ps1','PersistentHandoffWorker.ps1','Pipe.cs','UI/Client.ps1','UI/Pipe.cs','UI/Hu20-KioskDisplay.ps1')
$script:R17StoreMarker='BGM-R17-RELEASE-STORE-FIXTURE-V1'
function Test-R17Hash([object]$Value){return ($Value -is [string] -and $Value -cmatch '^[0-9a-f]{64}$')}
function Get-R17FileDigest([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function Assert-R17StorePlain([string]$Path) {
 $current=[IO.Path]::GetFullPath($Path)
 while($current){$item=Get-Item -LiteralPath $current -Force -ErrorAction Stop;if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Code-store link rejected.'};$current=[IO.Path]::GetDirectoryName($current)}
}
function Assert-R17StoreFixture([string]$Root) {
 $rootPath=[IO.Path]::GetFullPath($Root)
 $parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
 if([IO.Path]::GetDirectoryName($rootPath) -ine $parent -or [IO.Path]::GetFileName($rootPath) -cnotmatch '^BGM-R17-RELEASE-STORE-FIXTURE-[0-9a-f]{32}$'){throw 'Only isolated fixture root can use this review component.'}
 Assert-R17StorePlain $rootPath
 $marker=Join-Path $rootPath 'fixture.txt';Assert-R17StorePlain $marker
 if([IO.File]::ReadAllText($marker) -cne $script:R17StoreMarker){throw 'Fixture marker mismatch.'}
 $releases=Join-Path $rootPath 'Releases';Assert-R17StorePlain $releases
 if(-not([IO.Directory]::Exists($releases))){throw 'Release directory missing.'}
}
function Test-R17StoreFields($Value,[string[]]$Names){
 if($null -eq $Value -or $Value -isnot [pscustomobject]){return $false}
 $keys=@($Value.PSObject.Properties.Name)
 if($keys.Count -ne $Names.Count){return $false}
 foreach($n in $Names){if($keys -cnotcontains $n){return $false}}
 return $true
}
function Read-R17StoreJson([string]$Path,[int]$MaxBytes){
 Assert-R17StorePlain $Path;$f=Get-Item -LiteralPath $Path -Force
 if($f.PSIsContainer -or $f.Length -lt 2 -or $f.Length -gt $MaxBytes){throw 'Code-store metadata size rejected.'}
 return ([Text.UTF8Encoding]::new($false,$true).GetString([IO.File]::ReadAllBytes($Path))|ConvertFrom-Json -ErrorAction Stop)
}
function Read-R17ReleaseManifest([string]$Path,[string]$ExpectedDigest){
 if(-not(Test-R17Hash $ExpectedDigest)){throw 'Invalid expected manifest digest.'}
 Assert-R17StorePlain $Path
 if((Get-R17FileDigest $Path) -cne $ExpectedDigest){throw 'Release manifest integrity mismatch.'}
 $manifest=Read-R17StoreJson $Path 8192
 if(-not(Test-R17StoreFields $manifest @('schema','mode','version','files')) -or $manifest.schema -cne 'r17-code-release-v1' -or $manifest.mode -cne 'synthetic-only' -or $manifest.version -isnot [string] -or $manifest.version -cnotmatch '^\d{1,4}\.\d{1,4}\.\d{1,4}$' -or $manifest.files -isnot [array] -or $manifest.files.Count -ne $script:R17CodePaths.Count){throw 'Release manifest contract rejected.'}
 $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 foreach($row in $manifest.files){if(-not(Test-R17StoreFields $row @('path','sha256')) -or $row.path -isnot [string] -or $script:R17CodePaths -cnotcontains $row.path -or -not(Test-R17Hash $row.sha256) -or -not $seen.Add($row.path)){throw 'Release path or hash rejected.'}}
 return $manifest
}
function Assert-R17ReleaseContents([string]$Directory,[string]$Digest){
 Assert-R17StorePlain $Directory
 $m=Read-R17ReleaseManifest (Join-Path $Directory 'release-manifest.json') $Digest
 $allowed=@($script:R17CodePaths+@('release-manifest.json'));$actual=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 foreach($f in Get-ChildItem -LiteralPath $Directory -Force){
  if($f.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Release link rejected.'}
  if($f.PSIsContainer){if($f.Name -cne 'UI'){throw 'Unexpected release directory.'};foreach($u in Get-ChildItem -LiteralPath $f.FullName -Force){if($u.PSIsContainer -or ($u.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not $actual.Add('UI/'+$u.Name)){throw 'Unexpected UI entry.'}}}elseif(-not $actual.Add($f.Name)){throw 'Duplicate release entry.'}
 }
 if($actual.Count -ne $allowed.Count){throw 'Release file count mismatch.'}
 foreach($n in $allowed){if(-not $actual.Contains($n)){throw 'Release file set mismatch.'}}
 foreach($row in $m.files){$path=Join-Path $Directory $row.path.Replace('/','\');if((Get-R17FileDigest $path) -cne $row.sha256){throw 'Release code integrity mismatch.'}}
 return $m
}
function Get-R17ReleaseDirectory([string]$Root,[string]$Digest){
 Assert-R17StoreFixture $Root;if(-not(Test-R17Hash $Digest)){throw 'Invalid release identifier.'}
 return (Join-Path (Join-Path $Root 'Releases') ('r17-'+$Digest))
}
function Enter-R17StoreLock([string]$Root){
 Assert-R17StoreFixture $Root;$path=Join-Path $Root 'maintenance.lock'
 if(Test-Path -LiteralPath $path){Assert-R17StorePlain $path}
 return [IO.FileStream]::new($path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}
function Add-R17StoreRelease([string]$Root,[string]$Source,[string]$ManifestDigest){
 $lock=Enter-R17StoreLock $Root;$stage=$null
 try{
  $src=[IO.Path]::GetFullPath($Source);Assert-R17StorePlain $src
  if([IO.Path]::GetDirectoryName($src) -ine [IO.Path]::GetFullPath($Root) -or [IO.Path]::GetFileName($src) -cnotmatch '^Package[A-Za-z0-9]{1,24}$'){throw 'Only fixture package sources are allowed.'}
  $manifestPath=Join-Path $src 'release-manifest.json';$m=Assert-R17ReleaseContents $src $ManifestDigest
  $final=Get-R17ReleaseDirectory $Root $ManifestDigest
  if(Test-Path -LiteralPath $final){$null=Assert-R17ReleaseContents $final $ManifestDigest;return $ManifestDigest}
  $stage=Join-Path (Join-Path $Root 'Releases') ('.stage-'+[Guid]::NewGuid().ToString('N'))
  $null=[IO.Directory]::CreateDirectory($stage);$null=[IO.Directory]::CreateDirectory((Join-Path $stage 'UI'))
  foreach($row in $m.files){$rel=$row.path.Replace('/','\');$p=Join-Path $src $rel;Assert-R17StorePlain $p;if((Get-R17FileDigest $p) -cne $row.sha256){throw 'Source code integrity mismatch.'};[IO.File]::Copy($p,(Join-Path $stage $rel),$false)}
  [IO.File]::Copy($manifestPath,(Join-Path $stage 'release-manifest.json'),$false)
  $null=Assert-R17ReleaseContents $stage $ManifestDigest
  [IO.Directory]::Move($stage,$final);$stage=$null
  $null=Assert-R17ReleaseContents $final $ManifestDigest
  return $ManifestDigest
 }finally{
  try{if($null -ne $stage -and (Test-Path -LiteralPath $stage)){Assert-R17StorePlain $stage;Remove-Item -LiteralPath $stage -Recurse -Force}}finally{$lock.Dispose()}
 }
}
function Get-R17StoreSelection([string]$Root){
 Assert-R17StoreFixture $Root;$path=Join-Path $Root 'active-release.json'
 if(-not(Test-Path -LiteralPath $path)){return $null}
 $s=Read-R17StoreJson $path 1024
 if(-not(Test-R17StoreFields $s @('schema','active','previous')) -or $s.schema -cne 'r17-code-selector-v1' -or -not(Test-R17Hash $s.active) -or ($null -ne $s.previous -and (-not(Test-R17Hash $s.previous) -or $s.previous -ceq $s.active))){throw 'Release selector rejected.'}
 $dir=Get-R17ReleaseDirectory $Root $s.active;$m=Assert-R17ReleaseContents $dir $s.active
 return [pscustomobject]@{active=$s.active;previous=$s.previous;version=$m.version;directory=$dir}
}
function Write-R17StoreSelection([string]$Root,[string]$Active,[AllowNull()][object]$Previous){
 # Caller holds exclusive maintenance lock. Only complete verified directories are selectable.
 Assert-R17StoreFixture $Root
 $null=Assert-R17ReleaseContents (Get-R17ReleaseDirectory $Root $Active) $Active
 if($null -ne $Previous -and (-not(Test-R17Hash $Previous) -or $Previous -ceq $Active)){throw 'Invalid previous release identifier.'}
 $path=Join-Path $Root 'active-release.json';$tmp=Join-Path $Root ('selector-'+[Guid]::NewGuid().ToString('N')+'.tmp')
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes((@{schema='r17-code-selector-v1';active=$Active;previous=$Previous}|ConvertTo-Json -Compress))
 $created=$false
 try{$f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough);$created=$true;try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
  if(Test-Path -LiteralPath $path){Assert-R17StorePlain $path;[IO.File]::Replace($tmp,$path,[NullString]::Value)}else{[IO.File]::Move($tmp,$path)}
  $created=$false
 }finally{if($created -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force};[Array]::Clear($bytes,0,$bytes.Length)}
}
function Set-R17StoreRelease([string]$Root,[string]$Candidate,[AllowNull()][object]$ExpectedActive){
 # Future caller must first quiesce the service, validate the signed package and verify readiness.
 # No actual task changes in this fixture-only implementation.
 $lock=Enter-R17StoreLock $Root
 try{
  $selected=Get-R17StoreSelection $Root;$active=if($null -eq $selected){$null}else{$selected.active}
  if($active -cne $ExpectedActive){throw 'Active release changed; do not retry before inventory.'}
  $null=Assert-R17ReleaseContents (Get-R17ReleaseDirectory $Root $Candidate) $Candidate
  if($active -ceq $Candidate){return $selected}
  Write-R17StoreSelection $Root $Candidate $active
  $new=Get-R17StoreSelection $Root;if($new.active -cne $Candidate -or $new.previous -cne $active){throw 'Release selection not confirmed.'};return $new
 }finally{$lock.Dispose()}
}
function Restore-R17StorePrevious([string]$Root,[string]$ExpectedActive){
 $lock=Enter-R17StoreLock $Root
 try{
  # Recovery must still identify the exact expected selector even if candidate code is corrupt.
  $path=Join-Path $Root 'active-release.json';$s=Read-R17StoreJson $path 1024
  if(-not(Test-R17StoreFields $s @('schema','active','previous')) -or $s.schema -cne 'r17-code-selector-v1' -or -not(Test-R17Hash $s.active) -or -not(Test-R17Hash $s.previous) -or $s.active -cne $ExpectedActive -or $s.previous -ceq $s.active){throw 'Rollback selector unavailable or changed.'}
  $null=Assert-R17ReleaseContents (Get-R17ReleaseDirectory $Root $s.previous) $s.previous
  # Do not keep a potentially defective candidate as an automatic fallback.
  Write-R17StoreSelection $Root $s.previous $null
  $r=Get-R17StoreSelection $Root;if($r.active -cne $s.previous -or $null -ne $r.previous){throw 'Rollback not confirmed.'};return $r
 }finally{$lock.Dispose()}
}
