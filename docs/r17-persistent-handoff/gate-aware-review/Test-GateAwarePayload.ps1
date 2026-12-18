#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'maintenance-barrier\MaintenanceBarrier.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-SPLIT-LAYOUT-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
$script:passed=0;$created=$false;$lease=$null;$second=$null
function Check([bool]$Pass,[string]$Name){if(-not $Pass){throw "FAIL $Name"};$script:passed++;Write-Host "PASS $Name"}
function Reject([string]$Name,[scriptblock]$Action){$rejected=$false;try{$v=& $Action;if($v -is [IDisposable]){$v.Dispose()}}catch{$rejected=$true};Check $rejected $Name}
function Before([string]$Text,[string]$First,[string]$Second){$a=$Text.IndexOf($First,[StringComparison]::Ordinal);$b=$Text.IndexOf($Second,[StringComparison]::Ordinal);return ($a -ge 0 -and $b -gt $a)}
try{
 $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)')
 $null=[IO.Directory]::CreateDirectory($root,$acl);$created=$true
 [IO.File]::WriteAllText((Join-Path $root 'fixture.txt'),'BGM-R17-SPLIT-LAYOUT-FIXTURE-V1')
 $public=Join-Path $root 'UI';$null=[IO.Directory]::CreateDirectory($public)
 $ua=Get-Acl -LiteralPath $public
 $ua.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-4'),[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
 Set-Acl -LiteralPath $public -AclObject $ua
 Initialize-R17SplitDispatchers $root
 $a=Add-R17SplitSourceRelease $root '3.1.0';$b=Add-R17SplitSourceRelease $root '3.1.1'
 Set-R17SplitFixtureSelection $root $a $null
 $priv=Resolve-R17VersionedWorker $root;$pub=Resolve-R17VersionedUI $public
 $pm=Join-Path $priv.directory 'ActivityAdmission.ps1';$um=Join-Path $pub.directory 'ActivityAdmission.ps1'
 Check ($priv.manifest.files.Count -eq 12 -and $pub.manifest.files.Count -eq 12 -and (Get-R17LayoutDigest $pm) -ceq (Get-R17LayoutDigest $um)) 'both actual pinned payload halves contain identical shared admission source'
 Check ((Get-R17LayoutDigest $pm) -ceq (Get-R17LayoutDigest (Join-Path $script:R17LayoutSource 'payload\ActivityAdmission.ps1'))) 'fixture and staged payload use same module bytes'
 $w=[IO.File]::ReadAllText((Join-Path $priv.directory 'PersistentHandoffWorker.ps1'))
 $u=[IO.File]::ReadAllText((Join-Path $pub.directory 'Client.ps1'))
 Check (Before $w "throw 'Versioned R17 worker runtime is not released.'" 'ActivityAdmission.ps1') 'worker hard lock precedes any runtime loading'
 Check (Before $u "throw 'Versioned R17 client runtime is not released.'" 'ActivityAdmission.ps1') 'direct staged client hard lock precedes runtime loading'
 Check (Before $u 'Open-R17AdmissionLease $publicRoot' '$pipe.Connect(') 'client admission precedes actual pipe use'
 Check (Before $u 'Close-Hu20KioskDisplay' '$activity.Dispose()') 'client releases admission after display and pipe cleanup'
 Check (Before $w '$startupLease=Open-R17AdmissionLease $publicRoot' 'Invoke-R17HandoffRequest $id verify') 'startup verification path holds admission'
 Check (Before $w 'finally{$startupLease.Dispose()}' '$ready=$false') 'startup admission released before idle listener'
 Check (Before $w '$listener.GetAwaiter().GetResult()' '$activity=Open-R17AdmissionLease $publicRoot') 'idle listener does not hold operation lease'
 Check (Before $w '$activity=Open-R17AdmissionLease $publicRoot' '$r=Invoke-R17HandoffRequest $identity handoff $ticket') 'connected operation obtains admission before request'
 Check (Before $w '$pipe.Dispose()' '$activity.Dispose()') 'worker admission covers pipe cleanup'
 Check ($w.Contains('physicalCapture=$false') -and $w.Contains('attendancePersisted=$false') -and $u.Contains("'physicalCapture','productionRelease','attendancePersisted'")) 'synthetic-only flags unchanged in staged source'
 # Load only the admission utility, never either actual candidate entrypoint.
 . $um
 $installed=Join-Path (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST') 'UI'
 Reject 'actual installed admission remains unconditionally locked' {Open-R17AdmissionLease $installed}
 Reject 'missing gate fails closed' {Open-R17AdmissionLease $public}
 Initialize-R17BarrierFixture $root
 $lease=Open-R17AdmissionLease $public
 $second=Enter-R17FixtureActivity $root
 Check ($lease.CanRead -and $second.CanRead) 'payload admission and fixture coordinator use compatible shared leases'
 $second.Dispose();$second=$null
 $r=Publish-R17BarrierFixtureRequest $root $a $b
 Reject 'staged payload admission denies new work while pending' {Open-R17AdmissionLease $public}
 Reject 'staged payload lease prevents selector change' {Invoke-R17GateAwareFixtureSelection $root $r.transaction 300}
 Check ((Read-R17LayoutSelection $public).active -ceq $a) 'original selector unchanged with staged payload lease'
 $lease.Dispose();$lease=$null
 $result=Invoke-R17GateAwareFixtureSelection $root $r.transaction 1000
 Check ($result -ceq 'SELECTED_REVIEW_ONLY_PENDING_READINESS' -and (Resolve-R17VersionedWorker $root).digest -ceq $b) 'new gate-aware candidate selectable after activity cleanup only'
 Reject 'new candidate admission stays closed pending readiness' {Open-R17AdmissionLease $public}
}finally{
 foreach($f in @($second,$lease)){if($null -ne $f){$f.Dispose()}}
 if($created){Assert-R17SplitFixture $root;Remove-Item -LiteralPath $root -Recurse -Force}
}
Check (-not(Test-Path -LiteralPath $root)) 'fixture cleanup confirmed'
Write-Host "$script:passed GATE-AWARE SOURCE INTEGRATION CHECKS PASSED. No application runtime, installed changes, pipe, backend or attendance."
