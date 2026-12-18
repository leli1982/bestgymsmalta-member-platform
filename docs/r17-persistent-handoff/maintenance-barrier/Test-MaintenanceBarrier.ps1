#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'MaintenanceBarrier.ps1')
$root=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-SPLIT-LAYOUT-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
$script:passed=0;$created=$false;$child=$null;$lease=$null;$second=$null
function Check([bool]$Pass,[string]$Name){if(-not $Pass){throw "FAIL $Name"};$script:passed++;Write-Host "PASS $Name"}
function Reject([string]$Name,[scriptblock]$Action){$rejected=$false;try{$value=& $Action;if($value -is [IDisposable]){$value.Dispose()}}catch{$rejected=$true};Check $rejected $Name}
function Text([string]$Path,[string]$Value){[IO.File]::WriteAllText($Path,$Value,[Text.UTF8Encoding]::new($false))}
try{
 $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)')
 $null=[IO.Directory]::CreateDirectory($root,$acl);$created=$true
 Text (Join-Path $root 'fixture.txt') 'BGM-R17-SPLIT-LAYOUT-FIXTURE-V1'
 $public=Join-Path $root 'UI';$null=[IO.Directory]::CreateDirectory($public)
 $ua=Get-Acl -LiteralPath $public
 $ua.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-4'),[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
 Set-Acl -LiteralPath $public -AclObject $ua
 Reject 'non-fixture barrier writes refused' {Initialize-R17BarrierFixture ([IO.Path]::GetTempPath())}
 Initialize-R17SplitDispatchers $root
 $a=Add-R17SplitSourceRelease $root '3.0.0';$b=Add-R17SplitSourceRelease $root '3.0.1'
 Set-R17SplitFixtureSelection $root $a $null
 Initialize-R17BarrierFixture $root
 Reject 'existing gate initialization refused' {Initialize-R17BarrierFixture $root}
 $p=Assert-R17BarrierFixture $root
 $lease=Enter-R17FixtureActivity $root;$second=Enter-R17FixtureActivity $root
 Check ($lease.CanRead -and $second.CanRead) 'simultaneous activity leases admitted'
 $second.Dispose();$second=$null
 # Use a second actual process holding the same shared file; no app worker,
 # Windows scheduled task, pipe, backend or employee data.
 $helper=Join-Path $root 'lease-holder.ps1'
 Text $helper @'
param([string]$Root)
$ErrorActionPreference='Stop'
$handle=[IO.FileStream]::new((Join-Path $Root 'UI\MaintenanceGate\activity.lock'),[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
try{
 [IO.File]::WriteAllText((Join-Path $Root 'child-ready'),'ready')
 $w=[Diagnostics.Stopwatch]::StartNew()
 while(-not(Test-Path -LiteralPath (Join-Path $Root 'child-release')) -and $w.Elapsed.TotalSeconds -lt 30){Start-Sleep -Milliseconds 50}
 if(-not(Test-Path -LiteralPath (Join-Path $Root 'child-release'))){exit 9}
}finally{$handle.Dispose()}
'@
 $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
 $child=Start-Process -FilePath $ps -ArgumentList ('-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$helper+'" -Root "'+$root+'"') -PassThru -WindowStyle Hidden
 $w=[Diagnostics.Stopwatch]::StartNew()
 while(-not(Test-Path -LiteralPath (Join-Path $root 'child-ready')) -and -not $child.HasExited -and $w.Elapsed.TotalSeconds -lt 15){Start-Sleep -Milliseconds 50}
 Check ((Test-Path -LiteralPath (Join-Path $root 'child-ready')) -and -not $child.HasExited) 'independent fixture process holds activity lease'
 Reject 'wrong current release refused before publication' {Publish-R17BarrierFixtureRequest $root $b $a}
 Check (-not(Test-Path -LiteralPath $p.request)) 'failed publication leaves admission unchanged'
 $r=Publish-R17BarrierFixtureRequest $root $a $b
 Check ($r.old -ceq $a -and $r.candidate -ceq $b -and (Test-Path -LiteralPath $p.request)) 'durable request binds current and candidate releases'
 Reject 'new activity refused when maintenance pending' {Enter-R17FixtureActivity $root}
 Reject 'duplicate maintenance request refused' {Publish-R17BarrierFixtureRequest $root $a $b}
 Reject 'unknown transaction cannot switch' {Invoke-R17GateAwareFixtureSelection $root ([Guid]::NewGuid().ToString('N')) 100}
 $lease.Dispose();$lease=$null
 Reject 'independent active process prevents selector switch' {Invoke-R17GateAwareFixtureSelection $root $r.transaction 500}
 Check ((Read-R17LayoutSelection $public).active -ceq $a -and (Read-R17BarrierRequest $root).transaction -ceq $r.transaction) 'drain timeout retains original selector and durable request'
 Text (Join-Path $root 'child-release') 'release'
 if(-not $child.WaitForExit(15000)){throw 'Fixture holder failed to exit.'}
 Check ($child.ExitCode -eq 0) 'fixture activity completes normally'
 $result=Invoke-R17GateAwareFixtureSelection $root $r.transaction 2000
 Check ($result -ceq 'SELECTED_REVIEW_ONLY_PENDING_READINESS' -and (Resolve-R17VersionedWorker $root).digest -ceq $b -and (Resolve-R17VersionedUI $public).digest -ceq $b) 'both verified release halves switch only after shared lease drains'
 Check ((Read-R17LayoutSelection $public).previous -ceq $a -and (Read-R17BarrierRequest $root).transaction -ceq $r.transaction) 'previous release and pending request retained for authorized recovery'
 Reject 'selection alone never reopens admission' {Enter-R17FixtureActivity $root}
 Reject 'interrupted selected state cannot blindly retry' {Invoke-R17GateAwareFixtureSelection $root $r.transaction 100}
 Text $p.request 'invalid'
 Reject 'corrupt pending request fails closed for activity' {Enter-R17FixtureActivity $root}
 Reject 'corrupt pending request fails closed for selection' {Invoke-R17GateAwareFixtureSelection $root $r.transaction 100}
}finally{
 foreach($f in @($second,$lease)){if($null -ne $f){$f.Dispose()}}
 if($null -ne $child){if(-not $child.HasExited){Text (Join-Path $root 'child-release') 'release';if(-not $child.WaitForExit(5000)){$child.Kill();$child.WaitForExit()}};$child.Dispose()}
 if($created){Assert-R17SplitFixture $root;Remove-Item -LiteralPath $root -Recurse -Force}
}
Check (-not(Test-Path -LiteralPath $root)) 'fixture cleanup confirmed'
Write-Host "$script:passed NEW MAINTENANCE BARRIER CHECKS PASSED. No installed system, real runtime or attendance."
