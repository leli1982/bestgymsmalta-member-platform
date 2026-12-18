#Requires -Version 5.1
# Dedicated non-biometric persistent TEST service. No SDK, real match, or punch operation.
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
# Versioned installer review candidate: code and machine identity are distinct.
# Runtime remains locked until the exact installed dispatcher/migration is accepted.
throw 'Versioned R17 worker runtime is not released.'
$code=$PSScriptRoot
. (Join-Path $code 'Transport.ps1');. (Join-Path $code 'Vault.ps1');. (Join-Path $code 'Startup.ps1')
Assert-R17SyntheticWorker
$root=(Get-R17NativeStartupContract).root;$state=Join-Path $root 'State';$publicRoot=Join-Path $root 'UI'
. (Join-Path $code 'ActivityAdmission.ps1')
$releaseParent=Join-Path $root 'Releases'
if([IO.Path]::GetDirectoryName($code) -cne $releaseParent -or [IO.Path]::GetFileName($code) -cnotmatch '^r17-[0-9a-f]{64}$'){throw 'Invalid versioned persistent TEST code directory.'}
foreach($p in @($root,$state)){if((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Unsafe TEST root.'}}
$env:TEMP=$state;$env:TMP=$state;Add-Type -Path (Join-Path $code 'Pipe.cs')
$config=Get-Content -LiteralPath (Join-Path $root 'r17-service-config.json') -Raw|ConvertFrom-Json
if($config.origin -cne $script:R17Origin -or $config.protocol -cne 'R17' -or $config.gymId -cne 'bgm-talqroqq' -or [string]$config.terminalId -cnotmatch $script:R17Guid){throw 'Unexpected TEST config.'}
$flag=Join-Path $state 'verify-once.request';$proof=Join-Path $state 'provision-proof.txt'
if(Test-Path -LiteralPath $flag){
 # Startup provisioning is also an operation; never start it during maintenance.
 $startupLease=Open-R17AdmissionLease $publicRoot
 try{
 $id=Read-R17ServiceIdentity $root ([string]$config.terminalId);$v=Invoke-R17HandoffRequest $id verify
 if($v.terminalId -cne $config.terminalId -or $v.gymId -cne 'bgm-talqroqq' -or $v.verified -isnot [bool] -or -not $v.verified -or $v.attendanceEnabled -isnot [bool] -or $v.attendanceEnabled){throw 'Stopped terminal verification not confirmed.'}
 [IO.File]::WriteAllText($proof,'PASS_STOPPED_TERMINAL_LOCAL_SERVICE',[Text.UTF8Encoding]::new($false));Remove-Item -LiteralPath $flag -Force;$id=$null
 }finally{$startupLease.Dispose()}
}
$ready=$false
while($true){
 $pipe=$null;$bytes=$null;$ticket=$null;$identity=$null;$disconnect=$null;$activity=$null
 try{
  $pipe=[BgmR17IsolatedPipe]::Server();$listener=$pipe.WaitForConnectionAsync();if(-not $ready){Write-R17StartupReady;$ready=$true};$listener.GetAwaiter().GetResult()
  if(-not [BgmR17IsolatedPipe]::Interactive($pipe)){continue}
  # The idle listener holds no lease. Refuse a new connected operation when
  # the maintenance marker is present; hold admission through request cleanup.
  try{$activity=Open-R17AdmissionLease $publicRoot}catch{continue}
  $read=[BgmR17IsolatedPipe]::ReadExact($pipe,64);if(-not $read.Wait(5000)){continue};$bytes=$read.GetAwaiter().GetResult();$ticket=[Text.Encoding]::ASCII.GetString($bytes);$disconnect=[BgmR17IsolatedPipe]::WatchClose($pipe)
  if($ticket -cnotmatch '^[0-9a-f]{64}$' -or $disconnect.IsCompleted){continue}
  $identity=Read-R17ServiceIdentity $root ([string]$config.terminalId)
  $r=Invoke-R17HandoffRequest $identity handoff $ticket;$ticket=$null
  # Confirmed receipt only, no ticket or credential is persisted.
  [IO.File]::WriteAllText((Join-Path $state 'last-handoff.json'),(@{receiptId=$r.receiptId;scopeId=$r.scopeId;confirmedUtc=[DateTimeOffset]::UtcNow.ToString('o');physicalCapture=$false;productionRelease=$false;attendancePersisted=$false}|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
  if(-not $disconnect.IsCompleted){[BgmR17IsolatedPipe]::WriteFrame($pipe,(@{kind='handoff';receiptId=$r.receiptId;syntheticOnly=$true;physicalCapture=$false;productionRelease=$false;attendancePersisted=$false}|ConvertTo-Json -Compress))}
 }catch{if($null -ne $pipe -and $null -ne $disconnect -and -not $disconnect.IsCompleted){try{[BgmR17IsolatedPipe]::WriteFrame($pipe,'{"kind":"failure"}')}catch{}}}
 finally{try{if($null -ne $bytes){[Array]::Clear($bytes,0,$bytes.Length)};if($null -ne $pipe){$pipe.Dispose()};$identity=$null;$ticket=$null}finally{if($null -ne $activity){$activity.Dispose()}}}
 Start-Sleep -Milliseconds 100
}
