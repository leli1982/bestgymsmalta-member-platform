#Requires -Version 5.1
#Requires -RunAsAdministrator
param([switch]$Uninstall)
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Transport.ps1');. (Join-Path $PSScriptRoot 'Startup.ps1');. (Join-Path $PSScriptRoot 'Provisioning.ps1')
Assert-R17SyntheticInstaller
$c=Get-R17NativeStartupContract;$root=$c.root;$task=$c.taskName;$reg=$c.registryPath;$marker=Join-Path $root 'synthetic-handoff-install.txt';$state=Join-Path $root 'State';$ui=Join-Path $root 'UI'
function PlainTree([string]$Path){if((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link.'};foreach($f in Get-ChildItem -LiteralPath $Path -Recurse -Force){if($f.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unexpected link.'}}}
function Confirm-Task {
 $t=Get-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction Stop;$a=@($t.Actions);$tr=@($t.Triggers)
 if($a.Count -ne 1 -or $a[0].Execute -ine $c.executable -or $a[0].Arguments -cne $c.arguments -or $a[0].WorkingDirectory -ine $root -or $t.Principal.UserId -notin @('NT AUTHORITY\LOCAL SERVICE','LOCAL SERVICE','S-1-5-19') -or [string]$t.Principal.LogonType -ne 'ServiceAccount' -or [string]$t.Principal.RunLevel -ne 'Limited' -or $tr.Count -ne 1 -or $tr[0].CimClass.CimClassName -ne 'MSFT_TaskBootTrigger' -or -not $tr[0].Enabled -or [string]$t.Settings.ExecutionTimeLimit -notin @('PT0S','PT0H0M0S') -or [string]$t.Settings.MultipleInstances -ne 'IgnoreNew'){throw 'Unexpected synthetic service task configuration.'}
}
function Remove-OwnedInstall {
 PlainTree $root
 if((Get-Content -LiteralPath $marker -Raw) -cne 'BGM-R17-PERSISTENT-SYNTHETIC-HANDOFF-V1'){throw 'Not this installer.'}
 if(Test-Path -LiteralPath $reg){$key=Join-Path $reg 'shell\open\command';if((Get-Item -LiteralPath $key).GetValue('') -cne $c.uriCommand){throw 'URI ownership mismatch.'}}
 $t=Get-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction SilentlyContinue;if($null -ne $t){Confirm-Task;Stop-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction SilentlyContinue;$sw=[Diagnostics.Stopwatch]::StartNew();while((Get-ScheduledTask -TaskName $task -TaskPath '\').State -eq 'Running' -and $sw.Elapsed.TotalSeconds -lt 15){Start-Sleep -Milliseconds 250};if((Get-ScheduledTask -TaskName $task -TaskPath '\').State -eq 'Running'){throw 'Worker did not stop.'};Unregister-ScheduledTask -TaskName $task -TaskPath '\' -Confirm:$false}
 if(Test-Path -LiteralPath $reg){Remove-Item -LiteralPath $reg -Recurse -Force};PlainTree $root;Remove-Item -LiteralPath $root -Recurse -Force
 if((Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $reg) -or (Get-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction SilentlyContinue)){throw 'Cleanup incomplete.'}
}
$mutex=[Threading.Mutex]::new($false,'Global\BGM_R17_PERSISTENT_SYNTHETIC_SETUP');$owned=$false;$rootCreated=$false;$taskCreated=$false;$uriCreated=$false;$success=$false;$secret=$null;$share=$null;$record=$null;$preview=$null;$phase='precheck'
try{
 try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){throw 'Installer already running.'}
 if((Get-Item -LiteralPath (Split-Path -Parent $root)).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unsafe root parent.'}
 if($Uninstall){Remove-OwnedInstall;Write-Host 'PASS: isolated synthetic worker removed. V11.1 unchanged. Close/revoke the TEST scope and terminal in TEST admin.' -ForegroundColor Green;$success=$true;return}
 if((Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $reg) -or (Test-Path -LiteralPath 'HKCU:\SOFTWARE\Classes\bgm-hu20-r17-test') -or (Get-ScheduledTask -TaskName $task -TaskPath '\' -ErrorAction SilentlyContinue)){throw 'Existing installation or URI conflict. No overwrite.'}
 if([int](Get-CimInstance Win32_OperatingSystem).BuildNumber -lt 17763){throw 'Windows 10 1809 x64 or newer required.'}
 function Private([string]$Prompt){$x=Read-Host $Prompt -AsSecureString;$ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($x);try{return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)}finally{[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr);$x.Dispose()}}
 Write-Host 'BGM R17 PERSISTENT SYNTHETIC TEST ONLY. No driver, reader, fingerprint or attendance. Keep reader unplugged.' -ForegroundColor Yellow
 $id=(Read-Host 'New disabled R17 TEST terminal UUID').Trim().ToLowerInvariant();if($id -cnotmatch $script:R17Guid){throw 'Invalid R17 terminal UUID.'}
 $secret=(Private 'New terminal secret (masked)').Trim();if($secret -cnotmatch '^[0-9a-f]{64}$'){throw 'Invalid terminal secret.'}
 $share=Private 'Exact preview deployment Share link (masked)';$phase='preview';Write-Progress -Activity 'R17 synthetic TEST installation' -Status 'Confirming preview access' -PercentComplete 15
 $preview=New-R17PreviewRecord $share;$share=$null
 $registration=[pscustomobject]@{ok=$true;mode='synthetic-test';gymId='bgm-talqroqq';enabled=$false;terminalId=$id;terminalSecret=$secret};$secret=$null
 $phase='protected_files';$acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)(A;OICI;GRGX;;;LS)');$null=[IO.Directory]::CreateDirectory($root,$acl);$rootCreated=$true
 [IO.File]::WriteAllText($marker,'BGM-R17-PERSISTENT-SYNTHETIC-HANDOFF-V1',[Text.UTF8Encoding]::new($false));$null=[IO.Directory]::CreateDirectory($ui);$null=[IO.Directory]::CreateDirectory($state)
 $a=Get-Acl -LiteralPath $ui;$a.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-4'),[Security.AccessControl.FileSystemRights]::ReadAndExecute,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow));Set-Acl -LiteralPath $ui -AclObject $a
 $a=Get-Acl -LiteralPath $state;$a.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-5-19'),[Security.AccessControl.FileSystemRights]::Modify,[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit',[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow));Set-Acl -LiteralPath $state -AclObject $a
 $names=@('Transport.ps1','Startup.ps1','Preview.ps1','Provisioning.ps1','Vault.ps1','PersistentHandoffWorker.ps1','Pipe.cs','UI\Client.ps1','UI\Pipe.cs','UI\Hu20-KioskDisplay.ps1')
 foreach($n in $names){$src=Join-Path $PSScriptRoot $n;$dst=Join-Path $root $n;[IO.File]::Copy($src,$dst,$false);if((Get-FileHash -LiteralPath $src).Hash -cne (Get-FileHash -LiteralPath $dst).Hash){throw 'Integrity failed.'};if($dst.EndsWith('.ps1')){$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($dst,[ref]$tokens,[ref]$errors);if($errors.Count){throw 'PS parse failed.'}}}
 $phase='stopped_terminal';Write-Progress -Activity 'R17 synthetic TEST installation' -Status 'Verifying disabled terminal' -PercentComplete 45
 $null=Install-R17ProvisioningRecord $root $registration $preview;$registration=$null;$preview=$null
 [IO.File]::WriteAllText((Join-Path $state 'verify-once.request'),'SYNTHETIC',[Text.UTF8Encoding]::new($false))
 $phase='service';$action=New-ScheduledTaskAction -Execute $c.executable -Argument $c.arguments -WorkingDirectory $root;$principal=New-ScheduledTaskPrincipal -UserId $c.principal -LogonType ServiceAccount -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -StartWhenAvailable
 $trigger=New-ScheduledTaskTrigger -AtStartup;$trigger.ExecutionTimeLimit='PT0S';$null=Register-ScheduledTask -TaskName $task -TaskPath '\' -Action $action -Principal $principal -Settings $settings -Trigger $trigger -Description 'BGM R17 non-biometric synthetic handoff only';$taskCreated=$true
 Confirm-Task;$started=[DateTimeOffset]::UtcNow;Start-ScheduledTask -TaskName $task -TaskPath '\';Write-Progress -Activity 'R17 synthetic TEST installation' -Status 'Local Service verifying and listening' -PercentComplete 70
 if(-not(Wait-R17StartupReady $started) -or (Get-Content -LiteralPath (Join-Path $state 'provision-proof.txt') -Raw) -cne 'PASS_STOPPED_TERMINAL_LOCAL_SERVICE'){throw 'Local Service preflight not confirmed.'}
 $phase='uri';if((Test-Path -LiteralPath $reg) -or (Test-Path -LiteralPath 'HKCU:\SOFTWARE\Classes\bgm-hu20-r17-test')){throw 'URI conflict.'}
 $null=New-Item -Path $reg;$uriCreated=$true;Set-Item -LiteralPath $reg -Value 'URL:BGM R17 SYNTHETIC HANDOFF';$null=New-ItemProperty -LiteralPath $reg -Name 'URL Protocol' -Value '' -PropertyType String
 $key=Join-Path $reg 'shell\open\command';$null=New-Item -Path $key -Force;Set-Item -LiteralPath $key -Value $c.uriCommand;if((Get-Item -LiteralPath $key).GetValue('') -cne $c.uriCommand){throw 'URI not confirmed.'}
 $success=$true;Write-Progress -Activity 'R17 synthetic TEST installation' -Completed;Write-Host 'PASS: persistent Local Service verified disabled terminal and is listening. Open ONLY the isolated synthetic handoff page as ordinary TEST staff. No attendance enabled.' -ForegroundColor Green
}catch{Write-Warning ('Synthetic setup not confirmed at '+$phase+'. No credentials printed.');if(-not $Uninstall -and $rootCreated){try{if($uriCreated){Remove-Item -LiteralPath $reg -Recurse -Force};if($taskCreated){Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue;$sw=[Diagnostics.Stopwatch]::StartNew();while((Get-ScheduledTask -TaskName $task).State -eq 'Running' -and $sw.Elapsed.TotalSeconds -lt 15){Start-Sleep -Milliseconds 250};if((Get-ScheduledTask -TaskName $task).State -eq 'Running'){throw 'Worker did not stop.'};Unregister-ScheduledTask -TaskName $task -Confirm:$false};PlainTree $root;Remove-Item -LiteralPath $root -Recurse -Force}catch{Write-Warning 'Cleanup not confirmed. Do not retry until administrator review.'}}}
finally{$secret=$null;$share=$null;$record=$null;$preview=$null;$registration=$null;if($owned){$mutex.ReleaseMutex()};$mutex.Dispose()}
if(-not $success){exit 1};exit 0
