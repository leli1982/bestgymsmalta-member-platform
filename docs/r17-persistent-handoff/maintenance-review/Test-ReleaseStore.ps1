#Requires -Version 5.1
$ErrorActionPreference='Stop'
. "$PSScriptRoot\ReleaseStore.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-RELEASE-STORE-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
$script:passed=0
function Check([string]$Name,[scriptblock]$Test){
 if(-not (& $Test)){throw "FAIL: $Name"}
 $script:passed++;Write-Host "PASS: $Name"
}
function Reject([string]$Name,[scriptblock]$Test){
 $failed=$false;try{$null=& $Test}catch{$failed=$true}
 if(-not $failed){throw "Unexpected acceptance: $Name"}
 $script:passed++;Write-Host "PASS: $Name"
}
function Write-Text([string]$Path,[string]$Value){[IO.File]::WriteAllText($Path,$Value,[Text.UTF8Encoding]::new($false))}
function New-Package([string]$Name,[string]$Version){
 $dir=Join-Path $root $Name
 $null=[IO.Directory]::CreateDirectory((Join-Path $dir 'UI'))
 $rows=@(foreach($p in $script:R17CodePaths){
  $file=Join-Path $dir $p.Replace('/','\');Write-Text $file "harmless fixture $Version $p"
  @{path=$p;sha256=(Get-R17FileDigest $file)}
 })
 $manifest=Join-Path $dir 'release-manifest.json'
 Write-Text $manifest (@{schema='r17-code-release-v1';mode='synthetic-only';version=$Version;files=$rows}|ConvertTo-Json -Depth 4 -Compress)
 return [pscustomobject]@{dir=$dir;manifest=$manifest;digest=(Get-R17FileDigest $manifest)}
}
try{
 $null=[IO.Directory]::CreateDirectory((Join-Path $root 'Releases'))
 Write-Text (Join-Path $root 'fixture.txt') $script:R17StoreMarker
 $null=[IO.Directory]::CreateDirectory((Join-Path $root 'State'))
 $sentinels=@('State/worker-ready.json','r17-service-config.json','r17-service-credentials.dpapi')
 $sentinelHashes=@{}
 foreach($s in $sentinels){$p=Join-Path $root $s;Write-Text $p "dummy sentinel $s";$sentinelHashes[$s]=Get-R17FileDigest $p}
 $a=New-Package PackageA '1.0.0';$b=New-Package PackageB '1.1.0';$c=New-Package PackageC '1.2.0'
 Reject 'runtime integration locked' {Assert-R17ReleaseStoreRuntime}
 Reject 'non-fixture root rejected' {Assert-R17StoreFixture ([IO.Path]::GetTempPath())}
 Check 'initial staging has no activation' {(Add-R17StoreRelease $root $a.dir $a.digest) -ceq $a.digest -and $null -eq (Get-R17StoreSelection $root)}
 Check 'verified initial activation' {$r=Set-R17StoreRelease $root $a.digest $null;$r.active -ceq $a.digest -and $r.version -ceq '1.0.0' -and $null -eq $r.previous}
 Check 'new release staged without switching' {(Add-R17StoreRelease $root $b.dir $b.digest) -ceq $b.digest -and (Get-R17StoreSelection $root).active -ceq $a.digest}
 Reject 'unexpected active release rejected' {Set-R17StoreRelease $root $b.digest $null}
 Check 'switch retains previous verified release' {$r=Set-R17StoreRelease $root $b.digest $a.digest;$r.active -ceq $b.digest -and $r.previous -ceq $a.digest}
 Check 're-staging and selecting same release is idempotent' {(Add-R17StoreRelease $root $b.dir $b.digest) -ceq $b.digest -and (Set-R17StoreRelease $root $b.digest $b.digest).previous -ceq $a.digest}
 Check 'rollback restores old release' {$r=Restore-R17StorePrevious $root $b.digest;$r.active -ceq $a.digest -and $null -eq $r.previous}
 Write-Text (Join-Path $c.dir 'Transport.ps1') 'tampered fixture'
 Reject 'tampered package rejected' {Add-R17StoreRelease $root $c.dir $c.digest}
 Check 'failed staging leaves active pointer and no staged content' {(Get-R17StoreSelection $root).active -ceq $a.digest -and @(Get-ChildItem (Join-Path $root 'Releases') -Force -Filter '.stage-*').Count -eq 0 -and -not(Test-Path (Get-R17ReleaseDirectory $root $c.digest))}
 $d=New-Package PackageD '1.3.0'
 $m=Get-Content -LiteralPath $d.manifest -Raw | ConvertFrom-Json
 $m.files[0].path='../out-of-store.ps1'
 Write-Text $d.manifest ($m|ConvertTo-Json -Depth 4 -Compress)
 Reject 'manifest path traversal rejected' {Add-R17StoreRelease $root $d.dir (Get-R17FileDigest $d.manifest)}
 $e=New-Package PackageE '1.4.0';Write-Text (Join-Path $e.dir 'unexpected.txt') 'unexpected'
 Reject 'unexpected package file rejected' {Add-R17StoreRelease $root $e.dir $e.digest}
 $lock=Enter-R17StoreLock $root
 try{Reject 'concurrent writer rejected' {Set-R17StoreRelease $root $b.digest $a.digest}}finally{$lock.Dispose()}
 Check 'lock released after operation' {(Set-R17StoreRelease $root $b.digest $a.digest).active -ceq $b.digest}
 $bdir=Get-R17ReleaseDirectory $root $b.digest
 Write-Text (Join-Path $bdir 'Transport.ps1') 'corrupt active fixture'
 Reject 'corrupted active release fails closed' {Get-R17StoreSelection $root}
 Check 'known previous release recoverable despite current corruption' {(Restore-R17StorePrevious $root $b.digest).active -ceq $a.digest}
 Reject 'rollback without verified previous release rejected' {Restore-R17StorePrevious $root $a.digest}
 $f=New-Package PackageF '1.5.0';$null=Add-R17StoreRelease $root $f.dir $f.digest
 $null=Set-R17StoreRelease $root $f.digest $a.digest
 Write-Text (Join-Path (Get-R17ReleaseDirectory $root $a.digest) 'Transport.ps1') 'corrupt previous fixture'
 Reject 'corrupted previous release cannot become active' {Restore-R17StorePrevious $root $f.digest}
 Check 'rollback rejection preserves active release' {(Get-R17StoreSelection $root).active -ceq $f.digest}
 Reject 'unknown release rejected' {Set-R17StoreRelease $root ('0'*64) $f.digest}
 $selector=Join-Path $root 'active-release.json';Write-Text $selector '{"schema":"r17-code-selector-v1","active":"../../invalid","previous":null}'
 Reject 'malformed selector rejected' {Get-R17StoreSelection $root}
 Check 'registration/config/state sentinels unchanged' {
  foreach($s in $sentinels){if((Get-R17FileDigest (Join-Path $root $s)) -cne $sentinelHashes[$s]){return $false}}
  return $true
 }
 Write-Host "RESULT: $script:passed maintenance fixture checks passed. No service changes, reader, network or attendance."
}finally{
 if(Test-Path -LiteralPath $root){Remove-Item -LiteralPath $root -Recurse -Force}
}
