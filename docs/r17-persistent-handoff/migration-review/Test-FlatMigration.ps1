#Requires -Version 5.1
$ErrorActionPreference='Stop'
. "$PSScriptRoot\MigrateFlatLayout.ps1"
$script:passed=0;$script:roots=@()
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
function New-FlatFixture([ValidateSet('r17-r2-source','r17-r2-installer','r17-cp-diagnostic-reviewed')][string]$baselineId='r17-r2-source'){
 $root=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-SPLIT-LAYOUT-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
 $acl=[Security.AccessControl.DirectorySecurity]::new()
 $acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)')
 $null=[IO.Directory]::CreateDirectory($root,$acl);$script:roots+=@($root)
 Write-Text (Join-Path $root 'fixture.txt') 'BGM-R17-SPLIT-LAYOUT-FIXTURE-V1'
 Write-Text (Join-Path $root 'synthetic-handoff-install.txt') 'BGM-R17-PERSISTENT-SYNTHETIC-HANDOFF-V1'
 $public=Join-Path $root 'UI';$null=[IO.Directory]::CreateDirectory($public)
 $ua=Get-Acl -LiteralPath $public
 $ua.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-4'),[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
 Set-Acl -LiteralPath $public -AclObject $ua
 $null=[IO.Directory]::CreateDirectory((Join-Path $root 'State'))
 foreach($n in $script:R17FlatPins.Keys){
  $src=Join-Path $script:R17FlatSource $n;if((Get-R17LayoutDigest $src) -cne $script:R17FlatPins[$n]){throw 'Original source pin mismatch.'}
  $dest=Join-Path $root $n
  if($baselineId -cin @('r17-r2-installer','r17-cp-diagnostic-reviewed')){
   # Reconstruct the verified archive bytes in the fixture, preserving UTF-8 BOM.
   # The live inventory gate itself compares exact hashes, never normalizes.
   $text=[Text.UTF8Encoding]::new($false,$true).GetString([IO.File]::ReadAllBytes($src))
   $bytes=[Text.UTF8Encoding]::new($false,$true).GetBytes($text.Replace("`r`n","`n").Replace("`n","`r`n"))
   [IO.File]::WriteAllBytes($dest,$bytes)
   if((Get-R17LayoutDigest $dest) -cne $script:R17BinaryPins[$n]){throw 'Verified embedded R2 byte reconstruction mismatch.'}
  }else{[IO.File]::Copy($src,$dest,$false)}
 }
 if($baselineId -ceq 'r17-cp-diagnostic-reviewed'){
  $fixture=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'CP-Diagnostic-Code-Fixture.json') -Raw|ConvertFrom-Json
  if($fixture.schema -cne 'r17-cp-diagnostic-code-fixture-v1' -or @($fixture.files).Count -ne 2){throw 'Invalid CP review fixture.'}
  $seen=@()
  foreach($entry in $fixture.files){
   if($entry.path -cnotin @('Transport.ps1','PersistentHandoffWorker.ps1') -or $seen -ccontains $entry.path -or $entry.sha256 -cne $script:R17CpDiagnosticPins[$entry.path]){throw 'Unexpected CP review fixture file.'}
   $seen+=@($entry.path)
   $dest=Join-Path $root $entry.path;[IO.File]::WriteAllBytes($dest,[Convert]::FromBase64String($entry.base64))
   if((Get-R17LayoutDigest $dest) -cne $script:R17CpDiagnosticPins[$entry.path]){throw 'Reviewed CP fixture byte mismatch.'}
  }
 }
 $sentinels=@('State/existing-state.txt','r17-service-config.json','r17-service-credentials.dpapi')
 $hashes=@{};foreach($s in $sentinels){$p=Join-Path $root $s;Write-Text $p "dummy sentinel $s";$hashes[$s]=Get-R17LayoutDigest $p}
 return [pscustomobject]@{root=$root;sentinels=$hashes;workerAcl=(Get-R17MigrationAclView (Join-Path $root 'PersistentHandoffWorker.ps1')).digest;uiAcl=(Get-R17MigrationAclView (Join-Path $public 'Client.ps1')).digest}
}
function Test-FixtureIdentity($Fixture){
 foreach($p in $Fixture.sentinels.Keys){if((Get-R17LayoutDigest (Join-Path $Fixture.root $p)) -cne $Fixture.sentinels[$p]){return $false}}
 return $true
}
function Test-FlatBaseline([string]$Root){try{Assert-R17FlatFixtureBaseline $Root;return $true}catch{return $false}}
function Test-EntrypointAcls($Fixture){
 $w=Get-R17MigrationAclView (Join-Path $Fixture.root 'PersistentHandoffWorker.ps1')
 $u=Get-R17MigrationAclView (Join-Path $Fixture.root 'UI\Client.ps1')
 return ($w.digest -ceq $Fixture.workerAcl -and $u.digest -ceq $Fixture.uiAcl -and $w.explicitCount -eq 0 -and $u.explicitCount -eq 0)
}
try{
 $a=New-FlatFixture
 Check 'exact ten original R2 source files recognized before migration' {(Get-R17FlatFixtureInventory $a.root).Count -eq 10 -and (Test-FlatBaseline $a.root)}
 $digest=Prepare-R17FlatMigrationFixture $a.root
 Check 'prepared code store and durable journal do not overwrite any original entry point' {
  (Test-FlatBaseline $a.root) -and (Read-R17FlatMigrationJournal $a.root).candidate -ceq $digest -and (Resolve-R17VersionedWorker $a.root).digest -ceq $digest -and (Test-FixtureIdentity $a)
 }
 Reject 'prepared migration rejects unintended retry' {Prepare-R17FlatMigrationFixture $a.root}
 $status=Switch-R17FlatMigrationFixture $a.root 'worker'
 Check 'interruption after worker replacement leaves original UI and durable recovery journal' {
  $status -ceq 'INTERRUPTED_AFTER_FIRST_ENTRY' -and (Get-R17LayoutDigest (Join-Path $a.root 'PersistentHandoffWorker.ps1')) -ceq $script:R17Entrypoints[0].newHash -and
  (Get-R17LayoutDigest (Join-Path $a.root 'UI\Client.ps1')) -ceq $script:R17FlatPins['UI/Client.ps1'] -and (Test-Path (Join-Path $a.root 'migration-journal.json'))
 }
 Reject 'mixed entrypoint state cannot be retried as clean migration' {Switch-R17FlatMigrationFixture $a.root}
 $status=Restore-R17FlatMigrationFixture $a.root
 Check 'interrupted migration restores exact original flat code, ACLs and registration' {
  $status -ceq 'FLAT_CODE_RESTORED' -and (Test-FlatBaseline $a.root) -and (Test-EntrypointAcls $a) -and (Test-FixtureIdentity $a) -and (Test-Path (Join-Path $a.root 'migration-recovered.json'))
 }
 $b=New-FlatFixture;$null=Prepare-R17FlatMigrationFixture $b.root
 $status=Switch-R17FlatMigrationFixture $b.root
 Check 'both stable entrypoints switch to exact locked source while retaining journal' {
  $status -ceq 'SWITCHED_REVIEW_ONLY' -and (Test-EntrypointAcls $b) -and (Test-FixtureIdentity $b) -and
  (Get-R17LayoutDigest (Join-Path $b.root 'PersistentHandoffWorker.ps1')) -ceq $script:R17Entrypoints[0].newHash -and
  (Get-R17LayoutDigest (Join-Path $b.root 'UI\Client.ps1')) -ceq $script:R17Entrypoints[1].newHash -and (Test-Path (Join-Path $b.root 'migration-journal.json'))
 }
 $status=Restore-R17FlatMigrationFixture $b.root
 Check 'unconfirmed post-switch state restores both original entrypoints without runtime start' {$status -ceq 'FLAT_CODE_RESTORED' -and (Test-FlatBaseline $b.root) -and (Test-EntrypointAcls $b) -and (Test-FixtureIdentity $b)}
 $c=New-FlatFixture
 Write-Text (Join-Path $c.root 'PersistentHandoffWorker.ps1') 'unknown patched flat fixture'
 Reject 'unknown original source inventory refuses migration' {Prepare-R17FlatMigrationFixture $c.root}
 Check 'unknown inventory refusal does not stage or change registration' {-not(Test-Path (Join-Path $c.root 'MigrationBackup')) -and -not(Test-Path (Join-Path $c.root 'migration-journal.json')) -and (Test-FixtureIdentity $c)}
 $d=New-FlatFixture;$null=Prepare-R17FlatMigrationFixture $d.root;$null=Switch-R17FlatMigrationFixture $d.root
 $backupFile=Join-Path $d.root 'MigrationBackup\client.ps1';$original=[IO.File]::ReadAllBytes($backupFile)
 try{
  Write-Text $backupFile 'corrupt backup'
  Reject 'corrupt second backup blocks any rollback write' {Restore-R17FlatMigrationFixture $d.root}
  Check 'invalid backup preserves both changed entrypoints and recovery journal' {
   (Get-R17LayoutDigest (Join-Path $d.root 'PersistentHandoffWorker.ps1')) -ceq $script:R17Entrypoints[0].newHash -and
   (Get-R17LayoutDigest (Join-Path $d.root 'UI\Client.ps1')) -ceq $script:R17Entrypoints[1].newHash -and (Test-Path (Join-Path $d.root 'migration-journal.json'))
  }
 }finally{[IO.File]::WriteAllBytes($backupFile,$original)}
 $null=Restore-R17FlatMigrationFixture $d.root
 Check 'verified backup recovery restores exact flat layout' {(Test-FlatBaseline $d.root) -and (Test-FixtureIdentity $d)}
 $e=New-FlatFixture;$null=Prepare-R17FlatMigrationFixture $e.root
 $status=Restore-R17FlatMigrationFixture $e.root
 Check 'interruption before first replacement leaves original flat installation intact' {$status -ceq 'FLAT_CODE_RESTORED' -and (Test-FlatBaseline $e.root) -and (Test-FixtureIdentity $e)}
 $f=New-FlatFixture;$null=Prepare-R17FlatMigrationFixture $f.root
 # Inject interruption after the raw Windows ReplaceFile, before ACL repair.
 $dest=Join-Path $f.root 'PersistentHandoffWorker.ps1';$temp=Join-Path $f.root 'interruption-fixture.tmp'
 [IO.File]::Copy((Join-Path $script:R17LayoutSource 'WorkerDispatch.ps1'),$temp,$false)
 [IO.File]::Replace($temp,$dest,[NullString]::Value)
 $view=Get-R17MigrationAclView $dest
 Check 'raw interrupted replacement retains recognizable inherited ACL fingerprint' {$view.digest -ceq $f.workerAcl}
 $status=Restore-R17FlatMigrationFixture $f.root
 Check 'journal recovers interruption before ACL normalization and removes duplicate explicit rules' {$status -ceq 'FLAT_CODE_RESTORED' -and (Test-FlatBaseline $f.root) -and (Test-EntrypointAcls $f) -and (Test-FixtureIdentity $f)}
 $g=New-FlatFixture 'r17-r2-installer'
 Check 'all ten exact Windows R2 installer payload hashes recognized as one binary profile' {(Get-R17FlatFixtureProfile $g.root) -ceq 'r17-r2-installer'}
 $null=Prepare-R17FlatMigrationFixture $g.root
 Check 'journal preserves exact binary original profile not repository profile' {(Read-R17FlatMigrationJournal $g.root).baseline -ceq 'r17-r2-installer' -and (Get-R17LayoutDigest (Join-Path $g.root 'MigrationBackup\worker.ps1')) -ceq $script:R17BinaryPins['PersistentHandoffWorker.ps1']}
 $null=Switch-R17FlatMigrationFixture $g.root
 $status=Restore-R17FlatMigrationFixture $g.root
 Check 'binary-byte migration rollback restores exact installer bytes and ACLs' {$status -ceq 'FLAT_CODE_RESTORED' -and (Get-R17FlatFixtureProfile $g.root) -ceq 'r17-r2-installer' -and (Test-EntrypointAcls $g) -and (Test-FixtureIdentity $g)}
 $h=New-FlatFixture 'r17-r2-installer'
 [IO.File]::Copy((Join-Path $script:R17FlatSource 'Startup.ps1'),(Join-Path $h.root 'Startup.ps1'),$true)
 Reject 'mixed exact source and installer hashes are not accepted as a complete profile' {Prepare-R17FlatMigrationFixture $h.root}
 Check 'mixed profile refusal preserves original bytes and does not create backup' {-not(Test-Path (Join-Path $h.root 'MigrationBackup')) -and (Get-R17LayoutDigest (Join-Path $h.root 'Startup.ps1')) -ceq $script:R17FlatPins['Startup.ps1'] -and (Test-FixtureIdentity $h)}
 $i=New-FlatFixture 'r17-cp-diagnostic-reviewed'
 Check 'complete reviewed CP diagnostic profile matches all ten observed source hashes' {(Get-R17FlatFixtureProfile $i.root) -ceq 'r17-cp-diagnostic-reviewed'}
 $null=Prepare-R17FlatMigrationFixture $i.root
 Check 'journal binds reviewed diagnostic worker backup and complete CP baseline' {(Read-R17FlatMigrationJournal $i.root).baseline -ceq 'r17-cp-diagnostic-reviewed' -and (Get-R17LayoutDigest (Join-Path $i.root 'MigrationBackup\worker.ps1')) -ceq $script:R17CpDiagnosticPins['PersistentHandoffWorker.ps1']}
 $candidate=Resolve-R17VersionedWorker $i.root
 Check 'new candidate uses reviewed release transport rather than temporary diagnostic source' {(Get-R17LayoutDigest (Join-Path $candidate.directory 'Transport.ps1')) -ceq $script:R17FlatPins['Transport.ps1'] -and $candidate.digest -ceq (Read-R17FlatMigrationJournal $i.root).candidate}
 $null=Switch-R17FlatMigrationFixture $i.root
 $status=Restore-R17FlatMigrationFixture $i.root
 Check 'reviewed real CP baseline rollback restores exact diagnostic bytes, permissions and sentinels' {$status -ceq 'FLAT_CODE_RESTORED' -and (Get-R17FlatFixtureProfile $i.root) -ceq 'r17-cp-diagnostic-reviewed' -and (Test-EntrypointAcls $i) -and (Test-FixtureIdentity $i)}
 $j=New-FlatFixture 'r17-cp-diagnostic-reviewed'
 $orig=New-FlatFixture 'r17-r2-installer'
 [IO.File]::Copy((Join-Path $orig.root 'Transport.ps1'),(Join-Path $j.root 'Transport.ps1'),$true)
 Reject 'only one reviewed diagnostic patch is not a trusted complete profile' {Prepare-R17FlatMigrationFixture $j.root}
 Check 'partial diagnostic profile refuses before staging' {-not(Test-Path (Join-Path $j.root 'MigrationBackup')) -and (Test-FixtureIdentity $j)}



}finally{
 foreach($r in $script:roots){if(Test-Path -LiteralPath $r){Assert-R17SplitFixture $r;Remove-Item -LiteralPath $r -Recurse -Force}}
}
foreach($r in $script:roots){if(Test-Path -LiteralPath $r){throw 'Fixture cleanup incomplete.'}}
Write-Host "RESULT: $script:passed flat migration integration checks passed. Actual pinned sources, no runtime, network, reader, real credentials or attendance."
