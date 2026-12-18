# R17 no-capture reader-readiness diagnostic orchestration.
# $source supplied by the single EXE; no SDK install, network, attendance, or existing task changes.
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
$id=[Guid]::NewGuid().ToString('N');$root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) ('BGM-HU20-R17-READER-READINESS-'+$id);$state=Join-Path $root 'State';$task='BGM-R17-READER-READINESS-'+$id
$created=$false;$registered=$false;$success=$false;$cleanup=$false;$result='NOT_CONFIRMED';$stage='precheck'
try {
 $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not [Environment]::Is64BitProcess -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0 -or -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Administrator x64 required'}
 if($source -isnot [string] -or -not(Test-Path -LiteralPath $source -PathType Leaf)){throw 'Diagnostic source unavailable'}
 if((Get-Item -LiteralPath $source -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Diagnostic source link'}
 if((Get-Item -LiteralPath (Split-Path -Parent $root) -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Program Files link'}
 if((Test-Path -LiteralPath $root) -or (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue)){throw 'Unexpected diagnostic conflict'}
 $stage='protected staging';$acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)');$null=[IO.Directory]::CreateDirectory($root,$acl);$created=$true
 $null=[IO.Directory]::CreateDirectory($state);$acl=Get-Acl -LiteralPath $state;$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-19'),[Security.AccessControl.FileSystemRights]::Modify,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow));Set-Acl -LiteralPath $state -AclObject $acl
 $exe=Join-Path $root 'BGM-R17-Reader-Readiness-TEST.exe';[IO.File]::Copy($source,$exe,$false)
 if((Get-FileHash -LiteralPath $source).Hash -cne (Get-FileHash -LiteralPath $exe).Hash){throw 'Diagnostic copy integrity'}
 $stage='one-shot task';$action=New-ScheduledTaskAction -Execute $exe -Argument '--run-protected' -WorkingDirectory $root
 $principal=New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\LOCAL SERVICE' -LogonType ServiceAccount -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::FromMinutes(2)) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
 Register-ScheduledTask -TaskName $task -TaskPath '\' -Action $action -Principal $principal -Settings $settings -Description 'BGM R17 no-capture reader readiness, temporary diagnostic' | Out-Null;$registered=$true
 $t=Get-ScheduledTask -TaskName $task -TaskPath '\';$actions=@($t.Actions)
 if($actions.Count -ne 1 -or $actions[0].Execute -ine $exe -or $actions[0].Arguments -cne '--run-protected' -or $actions[0].WorkingDirectory -ine $root -or $t.Principal.UserId -notin @('NT AUTHORITY\LOCAL SERVICE','LOCAL SERVICE','S-1-5-19') -or [string]$t.Principal.LogonType -ne 'ServiceAccount' -or [string]$t.Principal.RunLevel -ne 'Limited' -or @($t.Triggers|Where-Object{$_}).Count -ne 0){throw 'Scheduled task identity not confirmed'}
 $stage='waiting for supervised open and close';Start-ScheduledTask -TaskName $task -TaskPath '\';$report=Join-Path $state 'result.txt';$sw=[Diagnostics.Stopwatch]::StartNew();$found=$false
 Write-Host 'Waiting for protected Local Service. This check calls only reader startup and close; do not place a finger.' -ForegroundColor Cyan
 while($sw.Elapsed.TotalSeconds -lt 100){if(Test-Path -LiteralPath $report -PathType Leaf){$found=$true;break};Start-Sleep -Milliseconds 500}
 if(-not $found){$result='DIAGNOSTIC_TIMEOUT'}else{
  $item=Get-Item -LiteralPath $report -Force;if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 256){throw 'Invalid report'}
  $lines=@(Get-Content -LiteralPath $report);if($lines.Count -ne 3){throw 'Invalid report line count'}
  $m=[regex]::Match($lines[0],'^RESULT: (OPEN_CLOSE_CONFIRMED|READER_TIMEOUT|CANCELLED|CONTAINMENT_UNCONFIRMED|READINESS_UNCONFIRMED|SDK_INTEGRITY_REJECTED|PROTECTED_IDENTITY_REJECTED|READER_INIT_FAILED|READER_OPEN_FAILED|READER_CLOSE_FAILED|SDK_STARTUP_UNCONFIRMED)$')
  if(-not $m.Success -or $lines[1] -cne 'PHYSICAL_CAPTURE: false' -or $lines[2] -cne 'ATTENDANCE_RECORDED: false'){throw 'Invalid report content'}
  $result=$m.Groups[1].Value;$success=$result -ceq 'OPEN_CLOSE_CONFIRMED'
 }
}catch {Write-Warning ('Diagnostic failed at '+$stage+'. No automatic retry.');$success=$false}
finally {
 try {
  if($registered){
   $t=Get-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction Stop
   if($t.State -eq 'Running'){Stop-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction Stop}
   $sw=[Diagnostics.Stopwatch]::StartNew();while((Get-ScheduledTask -TaskName $task -TaskPath '\').State -eq 'Running' -and $sw.Elapsed.TotalSeconds -lt 10){Start-Sleep -Milliseconds 250}
   if((Get-ScheduledTask -TaskName $task -TaskPath '\').State -eq 'Running'){throw 'Task cleanup not confirmed'}
   Unregister-ScheduledTask -TaskName $task -TaskPath '\' -Confirm:$false
   if(Get-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction SilentlyContinue){throw 'Task still exists'}
  }
  if($created){
   if((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected root link during cleanup'}
   foreach($p in Get-ChildItem -LiteralPath $root -Force){
    if(($p.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $p.Name -cnotin @('State','BGM-R17-Reader-Readiness-TEST.exe')){throw 'Unexpected staging entry'}
    if($p.Name -ceq 'State'){if(-not $p.PSIsContainer){throw 'Unexpected state entry'};foreach($f in Get-ChildItem -LiteralPath $p.FullName -Force){if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.Name -cnotin @('result.txt','result.tmp')){throw 'Unexpected diagnostic state entry'}}}elseif($p.PSIsContainer){throw 'Unexpected executable directory'}
   }
   Remove-Item -LiteralPath $root -Recurse -Force
   if(Test-Path -LiteralPath $root){throw 'Diagnostic staging cleanup not confirmed'}
  }
  $cleanup=$true
 }catch {Write-Warning ('Diagnostic cleanup not confirmed. Temporary name: '+$task);$success=$false}
 Write-Host ('RESULT: '+$result);Write-Host 'PHYSICAL_CAPTURE: false';Write-Host 'ATTENDANCE_RECORDED: false';Write-Host ('CLEANUP: '+$(if($cleanup){'PASS'}else{'NOT_CONFIRMED'}))
}
if($success -and $cleanup){exit 0};exit 1
