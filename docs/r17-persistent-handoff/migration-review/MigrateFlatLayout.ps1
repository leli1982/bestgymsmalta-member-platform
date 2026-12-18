#Requires -Version 5.1
# Exact-source flat-to-versioned migration review. Does not act on an installed root.
# Entry-point switching is tested on a disposable flat R2 source copy only.
Set-StrictMode -Version Latest
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'versioned-layout\InstallLayout.ps1')
$script:R17FlatSource=Join-Path (Split-Path -Parent $PSScriptRoot) 'windows'
$script:R17FlatPins=[ordered]@{
 'Transport.ps1'='e55a9bc0518430c5537b9604ea6c41f6c26593443490cda10be11c07cd3f8241'
 'Startup.ps1'='db65a007ef8c417cc7021757c8aefc426dc8b7f4d22cd42061babd8560215d62'
 'Preview.ps1'='518df1f17ff3cea1018d6c62d1d569e277afe1a1b63dd2014bb8c0b7f83601d5'
 'Provisioning.ps1'='dae8614e12dee76d24964d3c42fc6940d994bfdb550018ecba7344f8f150d3a0'
 'Vault.ps1'='b16f79d5add044edfb23982cdd512c6087b682879fa792a5a36893963a589b96'
 'PersistentHandoffWorker.ps1'='d880f9258a63719f22e73719a211c1071f1be0876a528eb264c161472d9d2053'
 'Pipe.cs'='5b2b86d794358ded52e4d8c4d7facc436720a80b684b099ff77cc811ae748197'
 'UI/Client.ps1'='76ac441eb0e832517ff7477440223b1fbcd138a375fe9e8da170db201aa795ee'
 'UI/Pipe.cs'='5b2b86d794358ded52e4d8c4d7facc436720a80b684b099ff77cc811ae748197'
 'UI/Hu20-KioskDisplay.ps1'='f41ee71b33297d6aa09df0845f0cdf878a2eee259447044e9f552b72217701d7'
}
$script:R17Entrypoints=@(
 @{path='PersistentHandoffWorker.ps1';backup='worker.ps1';candidate='WorkerDispatch.ps1';newHash='bcd3f423ef247d93f45bb8d09b2d26548d4a8fb93aa050addc0773f97abf0556'},
 @{path='UI/Client.ps1';backup='client.ps1';candidate='ClientDispatch.ps1';newHash='67d481411ba341cedab29e261c9cc73038fed598db497ef97c3f15ff31bc3a73'}
)
$script:R17ResolverPin='76e226b6bdfaa59ec36036cd351f67ec9aa12c5e7578b51d2d6b1f3c2baee4e6'
function Get-R17FlatFixtureInventory([string]$Root){
 Assert-R17SplitFixture $Root
 $marker=Join-Path $Root 'synthetic-handoff-install.txt';Assert-R17LayoutPlain $marker $Root
 if([IO.File]::ReadAllText($marker) -cne 'BGM-R17-PERSISTENT-SYNTHETIC-HANDOFF-V1'){throw 'Not a known R17 synthetic marker.'}
 $rows=@(foreach($name in $script:R17FlatPins.Keys){
  $p=Join-Path $Root $name;Assert-R17LayoutPlain $p $Root
  [pscustomobject]@{path=$name;hash=(Get-R17LayoutDigest $p);expected=$script:R17FlatPins[$name]}
 })
 return $rows
}
function Assert-R17FlatFixtureBaseline([string]$Root){
 $rows=@(Get-R17FlatFixtureInventory $Root)
 foreach($row in $rows){if($row.hash -cne $row.expected){throw ('Unknown flat source inventory: '+$row.path)}}
}
function Enter-R17FlatMigrationLock([string]$Root){
 Assert-R17SplitFixture $Root;$p=Join-Path $Root 'migration.lock'
 if(Test-Path -LiteralPath $p){Assert-R17LayoutPlain $p $Root}
 return [IO.FileStream]::new($p,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}
function Get-R17MigrationAclView([string]$Path){
 # Compare effective ACE semantics, ownership and inheritance, not cosmetic
 # SDDL auto-inherited control flags. An explicit duplicate must not persist.
 $acl=Get-Acl -LiteralPath $Path
 if($acl.AreAccessRulesProtected){throw 'Entrypoint ACL inheritance must be enabled.'}
 $sidType=[Security.Principal.SecurityIdentifier]
 $inherited=@($acl.GetAccessRules($false,$true,$sidType))
 $explicit=@($acl.GetAccessRules($true,$false,$sidType))
 if($inherited.Count -lt 1){throw 'Missing inherited entrypoint ACL.'}
 $key={param($r) ('{0}|{1}|{2}|{3}|{4}' -f $r.IdentityReference.Value,$r.AccessControlType,[int64]$r.FileSystemRights,$r.InheritanceFlags,$r.PropagationFlags)}
 $keys=@($inherited|ForEach-Object {& $key $_}|Sort-Object -CaseSensitive)
 foreach($rule in $explicit){if($keys -cnotcontains (& $key $rule)){throw 'Unexpected explicit ACL rule; do not normalize unknown permissions.'}}
 $text=@($acl.GetOwner($sidType).Value,$acl.GetGroup($sidType).Value,'inheritance-enabled')+$keys
 $sha=[Security.Cryptography.SHA256]::Create()
 try{$digest=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($text -join "`n")))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
 return [pscustomobject]@{digest=$digest;explicitCount=$explicit.Count;acl=$acl;explicit=$explicit}
}
function Repair-R17MigrationAcl([string]$Root,[string]$Path,[string]$ExpectedDigest){
 Assert-R17SplitFixture $Root;Assert-R17LayoutPlain $Path $Root
 if($Path -ine (Join-Path $Root 'PersistentHandoffWorker.ps1') -and $Path -ine (Join-Path $Root 'UI\Client.ps1')){throw 'Not a known entrypoint ACL.'}
 $view=Get-R17MigrationAclView $Path
 if($view.digest -cne $ExpectedDigest){throw 'Entrypoint inherited permissions changed.'}
 if($view.explicitCount -gt 0){
  # Windows ReplaceFile can materialize inherited ACEs as duplicates. Remove
  # only exact inherited duplicates, never a new/unknown permission.
  foreach($rule in $view.explicit){$view.acl.RemoveAccessRuleSpecific($rule)}
  $view.acl.SetAccessRuleProtection($false,$false)
  Set-Acl -LiteralPath $Path -AclObject $view.acl -ErrorAction Stop
 }
 $confirmed=Get-R17MigrationAclView $Path
 if($confirmed.digest -cne $ExpectedDigest -or $confirmed.explicitCount -ne 0){throw 'Entrypoint ACL restoration not confirmed.'}
}
function Write-R17FlatMigrationJournal([string]$Root,[string]$Digest,[string]$WorkerAcl,[string]$UiAcl){
 Assert-R17SplitFixture $Root
 if(-not(Test-R17LayoutDigest $Digest) -or -not(Test-R17LayoutDigest $WorkerAcl) -or -not(Test-R17LayoutDigest $UiAcl)){throw 'Invalid candidate or ACL digest.'}
 $path=Join-Path $Root 'migration-journal.json';$tmp=Join-Path $Root ('migration-'+[Guid]::NewGuid().ToString('N')+'.tmp')
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes(([ordered]@{schema='r17-flat-migration-fixture-v1';baseline='r17-r2-exact';candidate=$Digest;workerAcl=$WorkerAcl;uiAcl=$UiAcl}|ConvertTo-Json -Compress))
 $created=$false
 try{
  $f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough);$created=$true
  try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
  [IO.File]::Move($tmp,$path);$created=$false
 }finally{if($created -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force}}
}
function Read-R17FlatMigrationJournal([string]$Root){
 Assert-R17SplitFixture $Root
 $j=Read-R17LayoutJson (Join-Path $Root 'migration-journal.json') $Root 1024
 if(-not(Test-R17LayoutFields $j @('schema','baseline','candidate','workerAcl','uiAcl')) -or $j.schema -cne 'r17-flat-migration-fixture-v1' -or
    $j.baseline -cne 'r17-r2-exact' -or -not(Test-R17LayoutDigest $j.candidate) -or -not(Test-R17LayoutDigest $j.workerAcl) -or -not(Test-R17LayoutDigest $j.uiAcl)){throw 'Invalid migration journal.'}
 return $j
}
function Prepare-R17FlatMigrationFixture([string]$Root){
 $lock=Enter-R17FlatMigrationLock $Root
 try{
  Assert-R17FlatFixtureBaseline $Root
  $public=Join-Path $Root 'UI';$backup=Join-Path $Root 'MigrationBackup'
  foreach($p in @($backup,(Join-Path $Root 'Releases'),(Join-Path $public 'Releases'),(Join-Path $Root 'ReleaseResolver.ps1'),(Join-Path $public 'ReleaseResolver.ps1'),(Join-Path $public 'active-release.json'),(Join-Path $Root 'migration-journal.json'),(Join-Path $Root 'migration-recovered.json'))){
   if(Test-Path -LiteralPath $p){throw 'Existing migration state; do not retry without inventory.'}
  }
  $resolver=Join-Path $script:R17LayoutSource 'ReleaseResolver.ps1'
  if((Get-R17LayoutDigest $resolver) -cne $script:R17ResolverPin){throw 'Resolver source mismatch.'}
  foreach($e in $script:R17Entrypoints){if((Get-R17LayoutDigest (Join-Path $script:R17LayoutSource $e.candidate)) -cne $e.newHash){throw 'Dispatcher source mismatch.'}}
  $workerAcl=Get-R17MigrationAclView (Join-Path $Root 'PersistentHandoffWorker.ps1')
  $uiAcl=Get-R17MigrationAclView (Join-Path $Root 'UI\Client.ps1')
  if($workerAcl.explicitCount -ne 0 -or $uiAcl.explicitCount -ne 0){throw 'Unknown original explicit ACL; no migration.'}
  # All changes so far are side-by-side; no old entry point or identity is replaced.
  $null=[IO.Directory]::CreateDirectory($backup)
  foreach($e in $script:R17Entrypoints){$p=Join-Path $backup $e.backup;[IO.File]::Copy((Join-Path $Root $e.path),$p,$false);if((Get-R17LayoutDigest $p) -cne $script:R17FlatPins[$e.path]){throw 'Backup mismatch.'}}
  $null=[IO.Directory]::CreateDirectory((Join-Path $Root 'Releases'));$null=[IO.Directory]::CreateDirectory((Join-Path $public 'Releases'))
  [IO.File]::Copy($resolver,(Join-Path $Root 'ReleaseResolver.ps1'),$false);[IO.File]::Copy($resolver,(Join-Path $public 'ReleaseResolver.ps1'),$false)
  $digest=Add-R17SplitSourceRelease $Root '3.0.0'
  Set-R17SplitFixtureSelection $Root $digest $null
  # Persist recovery metadata before either stable entrypoint may be replaced.
  Write-R17FlatMigrationJournal $Root $digest $workerAcl.digest $uiAcl.digest
  return $digest
 }finally{$lock.Dispose()}
}
function Set-R17MigrationFixtureEntry([string]$Root,$Entry,[string]$Source,[string]$Expected,[string]$Replacement,[string]$AclDigest){
 Assert-R17SplitFixture $Root
 $allowed=@($script:R17Entrypoints|Where-Object {$_.path -ceq $Entry.path})
 if($allowed.Count -ne 1){throw 'Only the two known entrypoints can be replaced.'}
 $e=$allowed[0];$oldHash=$script:R17FlatPins[$e.path]
 $expectedSource=if($Expected -ceq $oldHash -and $Replacement -ceq $e.newHash){Join-Path $script:R17LayoutSource $e.candidate}elseif($Expected -ceq $e.newHash -and $Replacement -ceq $oldHash){Join-Path (Join-Path $Root 'MigrationBackup') $e.backup}else{throw 'Unknown entrypoint hash transition.'}
 if([IO.Path]::GetFullPath($Source) -ine [IO.Path]::GetFullPath($expectedSource)){throw 'Invalid entrypoint replacement source.'}
 $destination=Join-Path $Root $e.path
 Assert-R17LayoutPlain $destination $Root
 if((Get-R17LayoutDigest $destination) -cne $Expected -or (Get-R17LayoutDigest $Source) -cne $Replacement){throw 'Entry point inventory changed.'}
 $view=Get-R17MigrationAclView $destination;if($view.digest -cne $AclDigest){throw 'Entry point ACL inventory changed.'}
 $parent=Split-Path -Parent $destination
 $tmp=Join-Path $parent ('migration-entry-'+[Guid]::NewGuid().ToString('N')+'.tmp');$created=$false
 try{
  [IO.File]::Copy($Source,$tmp,$false);$created=$true
  if((Get-R17LayoutDigest $tmp) -cne $Replacement){throw 'Entry point copy mismatch.'}
  [IO.File]::Replace($tmp,$destination,[NullString]::Value);$created=$false
  if((Get-R17LayoutDigest $destination) -cne $Replacement){throw 'Entry point replacement not confirmed.'}
  Repair-R17MigrationAcl $Root $destination $AclDigest
 }finally{if($created -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force}}
}
function Assert-R17PreparedFlatMigration([string]$Root){
 $j=Read-R17FlatMigrationJournal $Root;$public=Join-Path $Root 'UI';$backup=Join-Path $Root 'MigrationBackup'
 if((Resolve-R17VersionedWorker $Root).digest -cne $j.candidate -or (Resolve-R17VersionedUI $public).digest -cne $j.candidate){throw 'Candidate release mismatch.'}
 foreach($p in @((Join-Path $Root 'ReleaseResolver.ps1'),(Join-Path $public 'ReleaseResolver.ps1'))){Assert-R17LayoutPlain $p $Root;if((Get-R17LayoutDigest $p) -cne $script:R17ResolverPin){throw 'Resolver pin mismatch.'}}
 foreach($e in $script:R17Entrypoints){
  $old=Join-Path $backup $e.backup;Assert-R17LayoutPlain $old $Root
  if((Get-R17LayoutDigest $old) -cne $script:R17FlatPins[$e.path] -or (Get-R17LayoutDigest (Join-Path $script:R17LayoutSource $e.candidate)) -cne $e.newHash){throw 'Backup or candidate mismatch.'}
 }
 return $j
}
function Switch-R17FlatMigrationFixture([string]$Root,[ValidateSet('worker','both')][string]$StopAfter='both'){
 # The future actual installer must quiesce the owned task and prevent URI launches first.
 # This fixture has no task or URI, and never starts either application entrypoint.
 $lock=Enter-R17FlatMigrationLock $Root
 try{
  $j=Assert-R17PreparedFlatMigration $Root
  Assert-R17FlatFixtureBaseline $Root
  # Verify both original ACL fingerprints BEFORE replacing the first entrypoint.
  foreach($e in $script:R17Entrypoints){
   $expected=if($e.backup -ceq 'worker.ps1'){$j.workerAcl}else{$j.uiAcl}
   $view=Get-R17MigrationAclView (Join-Path $Root $e.path)
   if($view.digest -cne $expected -or $view.explicitCount -ne 0){throw 'Original entrypoint ACL changed.'}
  }
  foreach($e in $script:R17Entrypoints){
   $expected=if($e.backup -ceq 'worker.ps1'){$j.workerAcl}else{$j.uiAcl}
   Set-R17MigrationFixtureEntry $Root $e (Join-Path $script:R17LayoutSource $e.candidate) $script:R17FlatPins[$e.path] $e.newHash $expected
   if($StopAfter -ceq 'worker'){return 'INTERRUPTED_AFTER_FIRST_ENTRY'}
  }
  # A changed entrypoint is not readiness. Keep the journal until actual runtime verification.
  return 'SWITCHED_REVIEW_ONLY'
 }finally{$lock.Dispose()}
}
function Restore-R17FlatMigrationFixture([string]$Root){
 $lock=Enter-R17FlatMigrationLock $Root
 try{
  $j=Read-R17FlatMigrationJournal $Root
  $backup=Join-Path $Root 'MigrationBackup';$journal=Join-Path $Root 'migration-journal.json';$recovered=Join-Path $Root 'migration-recovered.json'
  if(Test-Path -LiteralPath $recovered){throw 'Conflicting recovery journal.'}
  # Validate the entire known original code set AND both backups before any restoration.
  foreach($row in @(Get-R17FlatFixtureInventory $Root)){
   $e=@($script:R17Entrypoints|Where-Object {$_.path -ceq $row.path})
   if($row.hash -cne $row.expected -and ($e.Count -ne 1 -or $row.hash -cne $e[0].newHash)){throw 'Unknown installed code; manual review required.'}
  }
  foreach($e in $script:R17Entrypoints){
   $source=Join-Path $backup $e.backup;Assert-R17LayoutPlain $source $Root
   if((Get-R17LayoutDigest $source) -cne $script:R17FlatPins[$e.path]){throw 'Invalid rollback backup; no restoration attempted.'}
   $expected=if($e.backup -ceq 'worker.ps1'){$j.workerAcl}else{$j.uiAcl}
   if((Get-R17MigrationAclView (Join-Path $Root $e.path)).digest -cne $expected){throw 'Unknown entrypoint ACL; no restoration attempted.'}
  }
  foreach($e in $script:R17Entrypoints){
   $destination=Join-Path $Root $e.path
   $expected=if($e.backup -ceq 'worker.ps1'){$j.workerAcl}else{$j.uiAcl}
   if((Get-R17LayoutDigest $destination) -ceq $e.newHash){
    Set-R17MigrationFixtureEntry $Root $e (Join-Path $backup $e.backup) $e.newHash $script:R17FlatPins[$e.path] $expected
   }else{Repair-R17MigrationAcl $Root $destination $expected}
  }
  Assert-R17FlatFixtureBaseline $Root
  # Keep inert side-by-side staging and previous backup for inspection, not auto retry.
  [IO.File]::Move($journal,$recovered)
  return 'FLAT_CODE_RESTORED'
 }finally{$lock.Dispose()}
}
