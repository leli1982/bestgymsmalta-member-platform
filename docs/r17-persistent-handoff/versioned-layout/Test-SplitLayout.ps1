#Requires -Version 5.1
$ErrorActionPreference='Stop'
. "$PSScriptRoot\InstallLayout.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-SPLIT-LAYOUT-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
$script:passed=0;$created=$false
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
function Has-InteractiveRead([string]$Path){
 $rules=@((Get-Acl -LiteralPath $Path).GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])|Where-Object {$_.IdentityReference.Value -ceq 'S-1-5-4'})
 return ($rules.Count -eq 1 -and $rules[0].AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and ([int64]$rules[0].FileSystemRights -band [int64][Security.AccessControl.FileSystemRights]::ReadAndExecute) -eq [int64][Security.AccessControl.FileSystemRights]::ReadAndExecute -and ([int64]$rules[0].FileSystemRights -band [int64][Security.AccessControl.FileSystemRights]::Write) -eq 0)
}
try{
 $acl=[Security.AccessControl.DirectorySecurity]::new()
 $acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)')
 $null=[IO.Directory]::CreateDirectory($root,$acl);$created=$true
 Write-Text (Join-Path $root 'fixture.txt') 'BGM-R17-SPLIT-LAYOUT-FIXTURE-V1'
 $public=Join-Path $root 'UI';$null=[IO.Directory]::CreateDirectory($public)
 $ua=Get-Acl -LiteralPath $public
 $ua.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-4'),[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
 Set-Acl -LiteralPath $public -AclObject $ua
 $null=[IO.Directory]::CreateDirectory((Join-Path $root 'State'))
 $sentinels=@('State/existing-state.txt','r17-service-config.json','r17-service-credentials.dpapi')
 $sentinelHashes=@{};foreach($s in $sentinels){$p=Join-Path $root $s;Write-Text $p "dummy sentinel $s";$sentinelHashes[$s]=Get-R17LayoutDigest $p}
 Reject 'actual versioned runtime remains permanently locked in review source' {Assert-R17VersionedRuntime}
 Reject 'non-fixture mutation refused' {Initialize-R17SplitDispatchers ([IO.Path]::GetTempPath())}
 Initialize-R17SplitDispatchers $root
 foreach($file in @((Join-Path $root 'ReleaseResolver.ps1'),(Join-Path $root 'PersistentHandoffWorker.ps1'),(Join-Path $public 'ReleaseResolver.ps1'),(Join-Path $public 'Client.ps1'))){
  $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($file,[ref]$tokens,[ref]$errors);if($errors.Count){throw 'Dispatcher parse failure.'}
 }
 $a=Add-R17SplitSourceRelease $root '3.0.0'
 Check 'all twelve pinned R17 source entries pinned, parsed and staged across isolated trees' {
  $p=Assert-R17LayoutSide $root $a private;$u=Assert-R17LayoutSide $public $a public
  $p.manifest.files.Count -eq 12 -and $p.digest -ceq $u.digest -and -not(Test-Path (Join-Path $public 'active-release.json'))
 }
 Set-R17SplitFixtureSelection $root $a $null
 $p=Resolve-R17VersionedWorker $root;$u=Resolve-R17VersionedUI $public
 Check 'one selector resolves matching private worker and public UI code' {$p.digest -ceq $a -and $u.digest -ceq $a -and $p.directory -cne $u.directory}
 Check 'UI contains no private worker, vault module, config or credential file' {
  @(Get-ChildItem -LiteralPath $u.directory -Force|Where-Object {$_.Name -in @('Vault.ps1','PersistentHandoffWorker.ps1','r17-service-config.json','r17-service-credentials.dpapi')}).Count -eq 0
 }
 Check 'versioned worker uses code directory for components and fixed identity root for config' {
  $w=Get-Content -LiteralPath (Join-Path $p.directory 'PersistentHandoffWorker.ps1') -Raw
  $v=Get-Content -LiteralPath (Join-Path $p.directory 'Vault.ps1') -Raw
  $w.Contains('$code=$PSScriptRoot') -and $w.Contains("Join-Path "+'$code'+" 'Pipe.cs'") -and $w.Contains("Join-Path "+'$root'+" 'r17-service-config.json'") -and $v.Contains("Join-Path "+'$IdentityRoot'+" 'r17-service-credentials.dpapi'") -and -not $v.Contains('$PSScriptRoot')
 }
 Check 'interactive read-execute restricted to UI subtree by fixture ACL' {
  (Has-InteractiveRead $public) -and (Has-InteractiveRead (Join-Path $public 'active-release.json')) -and (Has-InteractiveRead (Join-Path $u.directory 'Client.ps1')) -and -not(Has-InteractiveRead (Join-Path $p.directory 'Vault.ps1')) -and -not(Has-InteractiveRead (Join-Path $root 'r17-service-credentials.dpapi'))
 }
 $hold=$p.directory+'.hold';[IO.Directory]::Move($p.directory,$hold)
 try{
  Check 'UI resolution independent of private code availability' {(Resolve-R17VersionedUI $public).digest -ceq $a}
  Reject 'worker fails closed when private release missing' {Resolve-R17VersionedWorker $root}
 }finally{[IO.Directory]::Move($hold,$p.directory)}
 $privateFile=Join-Path $p.directory 'Vault.ps1';$original=[IO.File]::ReadAllBytes($privateFile)
 try{
  Write-Text $privateFile 'tampered harmless fixture'
  Reject 'worker rejects modified private code' {Resolve-R17VersionedWorker $root}
  Check 'UI resolver never needs access to private bytes' {(Resolve-R17VersionedUI $public).digest -ceq $a}
 }finally{[IO.File]::WriteAllBytes($privateFile,$original)}
 $publicFile=Join-Path $u.directory 'Client.ps1';$original=[IO.File]::ReadAllBytes($publicFile)
 try{
  Write-Text $publicFile 'tampered harmless fixture'
  Reject 'UI rejects modified public code' {Resolve-R17VersionedUI $public}
  Reject 'worker rejects incomplete UI half of release' {Resolve-R17VersionedWorker $root}
 }finally{[IO.File]::WriteAllBytes($publicFile,$original)}
 $b=Add-R17SplitSourceRelease $root '3.0.1';$bdir=(Assert-R17LayoutSide $public $b public).directory
 $hold=$bdir+'.hold';[IO.Directory]::Move($bdir,$hold)
 try{
  Reject 'selector cannot publish a one-sided update' {Set-R17SplitFixtureSelection $root $b $a}
  Check 'original worker/UI selector remains consistent after incomplete update' {(Resolve-R17VersionedWorker $root).digest -ceq $a -and (Resolve-R17VersionedUI $public).digest -ceq $a}
 }finally{[IO.Directory]::Move($hold,$bdir)}
 Set-R17SplitFixtureSelection $root $b $a
 Check 'atomic selector switches both trees while retaining old release' {(Resolve-R17VersionedWorker $root).digest -ceq $b -and (Resolve-R17VersionedUI $public).digest -ceq $b -and (Read-R17LayoutSelection $public).previous -ceq $a -and (Has-InteractiveRead (Join-Path $public 'active-release.json'))}
 Check 'stable dispatchers unchanged during release selection' {
  (Get-R17LayoutDigest (Join-Path $root 'PersistentHandoffWorker.ps1')) -ceq (Get-R17LayoutDigest (Join-Path $PSScriptRoot 'WorkerDispatch.ps1')) -and
  (Get-R17LayoutDigest (Join-Path $public 'Client.ps1')) -ceq (Get-R17LayoutDigest (Join-Path $PSScriptRoot 'ClientDispatch.ps1'))
 }
 Check 'real source staging and selector switching leave dummy registration and state intact' {
  foreach($s in $sentinels){if((Get-R17LayoutDigest (Join-Path $root $s)) -cne $sentinelHashes[$s]){return $false}}
  return $true
 }
}finally{
 if($created -and (Test-Path -LiteralPath $root)){Assert-R17SplitFixture $root;Remove-Item -LiteralPath $root -Recurse -Force}
}
if(Test-Path -LiteralPath $root){throw 'Fixture cleanup not confirmed.'}
Write-Host "RESULT: $script:passed split layout integration checks passed. Actual pinned R17 sources, no runtime, network, reader, credentials or attendance."
