#Requires -Version 5.1
# Disposable scheduled task lifecycle test. No actual kiosk, credentials, SDK or network.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Maintenance.ps1"
$root=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-RELEASE-STORE-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
$script:passed=0;$taskCreated=$false;$rootCreated=$false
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
  $file=Join-Path $dir $p.Replace('/','\');Write-Text $file "harmless unexecuted fixture $Version $p"
  @{path=$p;sha256=(Get-R17FileDigest $file)}
 })
 $manifest=Join-Path $dir 'release-manifest.json'
 Write-Text $manifest (@{schema='r17-code-release-v1';mode='synthetic-only';version=$Version;files=$rows}|ConvertTo-Json -Depth 4 -Compress)
 return (Add-R17StoreRelease $root $dir (Get-R17FileDigest $manifest))
}
try{
 # Local Service may read fixture code but modify only fixture State.
 $acl=[Security.AccessControl.DirectorySecurity]::new()
 $acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)')
 $null=[IO.Directory]::CreateDirectory($root,$acl);$rootCreated=$true
 $null=[IO.Directory]::CreateDirectory((Join-Path $root 'Releases'))
 Write-Text (Join-Path $root 'fixture.txt') $script:R17StoreMarker
 $state=Join-Path $root 'State';$null=[IO.Directory]::CreateDirectory($state)
 $sa=Get-Acl -LiteralPath $state
 $sa.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-19'),[Security.AccessControl.FileSystemRights]::Modify,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
 Set-Acl -LiteralPath $state -AclObject $sa
 Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'FixtureWorker.ps1') -Destination (Join-Path $root 'FixtureWorker.ps1')
 $sentinels=@('State/existing-state.txt','r17-service-config.json','r17-service-credentials.dpapi')
 $sentinelHashes=@{};foreach($s in $sentinels){$p=Join-Path $root $s;Write-Text $p "dummy sentinel $s";$sentinelHashes[$s]=Get-R17FileDigest $p}
 $a=New-Package PackageA '1.0.0';$b=New-Package PackageB '1.1.0';$bad=New-Package PackageBad '9.9.9';$c=New-Package PackageC '1.2.0'
 $null=Set-R17StoreRelease $root $a $null
 $contract=Get-R17MaintenanceTask $root
 if(Get-ScheduledTask -TaskName $contract.name -TaskPath '\' -ErrorAction SilentlyContinue){throw 'Unexpected fixture task collision.'}
 $action=New-ScheduledTaskAction -Execute $contract.exe -Argument $contract.arguments -WorkingDirectory $root
 $principal=New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\LOCAL SERVICE' -LogonType ServiceAccount -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
 $null=Register-ScheduledTask -TaskName $contract.name -TaskPath '\' -Action $action -Principal $principal -Settings $settings -Description 'Disposable no-network maintenance fixture'
 $taskCreated=$true
 $initial=Start-R17MaintenanceWorker $root $a
 Check 'initial real Local Service fixture worker ready' {$initial.release -ceq $a -and $initial.identity -ceq 'S-1-5-19' -and $initial.session -eq 0}
 $updated=Invoke-R17FixtureUpgrade $root $b $a
 Check 'update stops old worker and starts fresh candidate' {$updated.status -ceq 'UPDATED' -and $updated.release -ceq $b -and $updated.ready.challenge -cne $initial.challenge -and $updated.ready.startTicks -cne $initial.startTicks}
 Check 'successful update clears journal and retains previous code' { -not(Test-Path (Join-Path $root 'maintenance-journal.json')) -and (Get-R17StoreSelection $root).previous -ceq $a}
 $rolled=Invoke-R17FixtureUpgrade $root $bad $b
 Check 'startup failure rolls back and starts fresh previous worker' {$rolled.status -ceq 'ROLLED_BACK' -and $rolled.release -ceq $b -and $rolled.ready.challenge -cne $updated.ready.challenge -and $rolled.ready.startTicks -cne $updated.ready.startTicks}
 Check 'failed candidate is not selectable as fallback' {$s=Get-R17StoreSelection $root;$s.active -ceq $b -and $null -eq $s.previous -and -not(Test-Path (Join-Path $root 'maintenance-journal.json'))}
 # Simulate interruption after switching the selector and starting the candidate.
 Write-R17FixtureMetadata $root 'maintenance-journal.json' @{schema='fixture-maintenance-v1';old=$b;candidate=$c}
 Stop-R17MaintenanceWorker $root;$null=Set-R17StoreRelease $root $c $b
 $interrupted=Start-R17MaintenanceWorker $root $c
 Reject 'interrupted transaction rejects another update' {Invoke-R17FixtureUpgrade $root $a $c}
 $recovered=Repair-R17InterruptedMaintenance $root
 Check 'interrupted candidate activation restores last known good worker' {$recovered.release -ceq $b -and $recovered.challenge -cne $interrupted.challenge -and $recovered.startTicks -cne $interrupted.startTicks -and -not(Test-Path (Join-Path $root 'maintenance-journal.json'))}
 # Simulate interruption before stopping the worker.
 Write-R17FixtureMetadata $root 'maintenance-journal.json' @{schema='fixture-maintenance-v1';old=$b;candidate=$c}
 $recovered2=Repair-R17InterruptedMaintenance $root
 Check 'interruption before selection also recovers original worker' {$recovered2.release -ceq $b -and $recovered2.challenge -cne $recovered.challenge}
 # Unrelated selector must never trigger automatic recovery.
 Write-R17FixtureMetadata $root 'maintenance-journal.json' @{schema='fixture-maintenance-v1';old=$a;candidate=$c}
 Reject 'unexpected selector refuses automatic recovery' {Repair-R17InterruptedMaintenance $root}
 Check 'unexpected-selector rejection leaves worker running and journal retained' {(Get-R17OwnedMaintenanceTask $root).State -eq 'Running' -and (Get-R17StoreSelection $root).active -ceq $b -and (Test-Path (Join-Path $root 'maintenance-journal.json'))}
 Remove-Item -LiteralPath (Join-Path $root 'maintenance-journal.json') -Force
 Check 'dummy credential/config/state bytes unchanged across all transitions' {
  foreach($s in $sentinels){if((Get-R17FileDigest (Join-Path $root $s)) -cne $sentinelHashes[$s]){return $false}}
  return $true
 }
 Stop-R17MaintenanceWorker $root
 Unregister-ScheduledTask -TaskName $contract.name -TaskPath '\' -Confirm:$false -ErrorAction Stop;$taskCreated=$false
 Check 'owned fixture worker/task removed' {$null -eq (Get-ScheduledTask -TaskName $contract.name -TaskPath '\' -ErrorAction SilentlyContinue)}
}finally{
 if($taskCreated){Stop-R17MaintenanceWorker $root;Unregister-ScheduledTask -TaskName $contract.name -TaskPath '\' -Confirm:$false -ErrorAction Stop;$taskCreated=$false}
 if($rootCreated -and (Test-Path -LiteralPath $root)){Assert-R17StoreFixture $root;Remove-Item -LiteralPath $root -Recurse -Force}
}
if(Test-Path -LiteralPath $root){throw 'Fixture cleanup not confirmed.'}
Write-Host "RESULT: $script:passed Windows lifecycle checks passed; fixture cleanup confirmed. No kiosk, network, fingerprint or attendance."
