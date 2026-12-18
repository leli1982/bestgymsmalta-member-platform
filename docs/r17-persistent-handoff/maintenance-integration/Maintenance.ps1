#Requires -Version 5.1
# Isolated installer lifecycle integration. Actual installed roots are disallowed.
Set-StrictMode -Version Latest
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'maintenance-review\ReleaseStore.ps1')
function Get-R17MaintenanceTask([string]$Root){
 Assert-R17StoreFixture $Root
 $id=[IO.Path]::GetFileName($Root).Substring('BGM-R17-RELEASE-STORE-FIXTURE-'.Length)
 $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
 $worker=Join-Path $Root 'FixtureWorker.ps1';Assert-R17StorePlain $worker
 return [pscustomobject]@{
  name=('BGM-R17-MAINTENANCE-FIXTURE-'+$id);exe=$ps;root=$Root;
  arguments=('-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$worker+'" -Root "'+$Root+'"')
 }
}
function Get-R17OwnedMaintenanceTask([string]$Root){
 $c=Get-R17MaintenanceTask $Root
 $t=Get-ScheduledTask -TaskName $c.name -TaskPath '\' -ErrorAction Stop
 $actions=@($t.Actions)
 if($actions.Count -ne 1 -or $actions[0].Execute -ine $c.exe -or $actions[0].Arguments -cne $c.arguments -or
    $actions[0].WorkingDirectory -ine $Root -or $t.Principal.UserId -notin @('NT AUTHORITY\LOCAL SERVICE','LOCAL SERVICE','S-1-5-19') -or
    [string]$t.Principal.LogonType -ne 'ServiceAccount' -or [string]$t.Principal.RunLevel -ne 'Limited' -or
    [string]$t.Settings.MultipleInstances -ne 'IgnoreNew'){throw 'Unexpected fixture task configuration.'}
 return $t
}
function Stop-R17MaintenanceWorker([string]$Root){
 $t=Get-R17OwnedMaintenanceTask $Root
 if($t.State -eq 'Running'){Stop-ScheduledTask -TaskName $t.TaskName -TaskPath '\' -ErrorAction Stop}
 $sw=[Diagnostics.Stopwatch]::StartNew()
 while($sw.Elapsed.TotalSeconds -lt 15){
  $t=Get-R17OwnedMaintenanceTask $Root
  if($t.State -eq 'Ready' -or $t.State -eq 'Disabled'){return}
  Start-Sleep -Milliseconds 250
 }
 throw 'Fixture worker stop not confirmed.'
}
function Write-R17FixtureMetadata([string]$Root,[ValidateSet('maintenance-journal.json','start-request.json')][string]$Name,$Value){
 Assert-R17StoreFixture $Root
 $path=Join-Path $Root $Name;$tmp=Join-Path $Root ('metadata-'+[Guid]::NewGuid().ToString('N')+'.tmp')
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes(($Value|ConvertTo-Json -Compress))
 $created=$false
 try{
  $f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough);$created=$true
  try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
  if(Test-Path -LiteralPath $path){Assert-R17StorePlain $path;[IO.File]::Replace($tmp,$path,[NullString]::Value)}else{[IO.File]::Move($tmp,$path)}
  $created=$false
 }finally{if($created -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force}}
}
function Start-R17MaintenanceWorker([string]$Root,[string]$Release){
 $t=Get-R17OwnedMaintenanceTask $Root
 if($t.State -ne 'Ready' -or (Get-R17StoreSelection $Root).active -cne $Release){throw 'Fixture not ready for worker start.'}
 $c=Get-R17MaintenanceTask $Root;$challenge=[Guid]::NewGuid().ToString('N')
 Write-R17FixtureMetadata $Root 'start-request.json' @{challenge=$challenge;release=$Release}
 $started=[DateTimeOffset]::UtcNow
 Start-ScheduledTask -TaskName $c.name -TaskPath '\' -ErrorAction Stop
 $sw=[Diagnostics.Stopwatch]::StartNew();$seenRunning=$false
 while($sw.Elapsed.TotalSeconds -lt 30){
  $t=Get-R17OwnedMaintenanceTask $Root
  if($t.State -eq 'Running'){
   $seenRunning=$true;$p=$null
   try{
    $ready=Read-R17StoreJson (Join-Path $Root 'State\fixture-ready.json') 1024
    if(-not(Test-R17StoreFields $ready @('schema','challenge','release','pid','startTicks','identity','session','physicalCapture','attendance')) -or
       $ready.schema -cne 'fixture-readiness-v1' -or $ready.challenge -cne $challenge -or $ready.release -cne $Release -or
       $ready.identity -cne 'S-1-5-19' -or $ready.session -ne 0 -or $ready.physicalCapture -isnot [bool] -or $ready.physicalCapture -or
       $ready.attendance -isnot [bool] -or $ready.attendance){throw 'Stale or invalid fixture marker.'}
    $p=Get-Process -Id ([int]$ready.pid) -ErrorAction Stop
    if($p.SessionId -eq 0 -and $p.Path -ieq $c.exe -and $p.StartTime.ToUniversalTime().Ticks.ToString() -ceq $ready.startTicks -and
       [DateTimeOffset]$p.StartTime -ge $started){
     $process=Get-CimInstance Win32_Process -Filter ('ProcessId='+$p.Id) -ErrorAction Stop
     $owner=Invoke-CimMethod -InputObject $process -MethodName GetOwnerSid -ErrorAction Stop
     if($owner.ReturnValue -eq 0 -and $owner.Sid -ceq 'S-1-5-19'){return $ready}
    }
   }catch{}finally{if($null -ne $p){$p.Dispose()}}
  }elseif($seenRunning -and $t.State -eq 'Ready'){break}
  Start-Sleep -Milliseconds 250
 }
 throw 'Fresh fixture worker readiness not confirmed.'
}
function Enter-R17MaintenanceTransaction([string]$Root){
 Assert-R17StoreFixture $Root;$path=Join-Path $Root 'transaction.lock'
 if(Test-Path -LiteralPath $path){Assert-R17StorePlain $path}
 return [IO.FileStream]::new($path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}
function Read-R17MaintenanceJournal([string]$Root){
 $j=Read-R17StoreJson (Join-Path $Root 'maintenance-journal.json') 1024
 if(-not(Test-R17StoreFields $j @('schema','old','candidate')) -or $j.schema -cne 'fixture-maintenance-v1' -or
    -not(Test-R17Hash $j.old) -or -not(Test-R17Hash $j.candidate) -or $j.old -ceq $j.candidate){throw 'Invalid maintenance journal.'}
 return $j
}
function Restore-R17MaintenanceCore([string]$Root){
 # Caller holds the transaction lock. The journal must exist and is never guessed.
 $j=Read-R17MaintenanceJournal $Root
 $s=Read-R17StoreJson (Join-Path $Root 'active-release.json') 1024
 if(-not(Test-R17StoreFields $s @('schema','active','previous')) -or $s.schema -cne 'r17-code-selector-v1' -or
    $s.active -cnotin @($j.old,$j.candidate) -or ($s.active -ceq $j.candidate -and $s.previous -cne $j.old)){throw 'Unexpected selector; manual fixture review required.'}
 # Verify trusted rollback code BEFORE stopping any worker.
 $null=Assert-R17ReleaseContents (Get-R17ReleaseDirectory $Root $j.old) $j.old
 Stop-R17MaintenanceWorker $Root
 if($s.active -ceq $j.candidate){$null=Restore-R17StorePrevious $Root $j.candidate}else{
  if((Get-R17StoreSelection $Root).active -cne $j.old){throw 'Old selector changed.'}
 }
 $ready=Start-R17MaintenanceWorker $Root $j.old
 Remove-Item -LiteralPath (Join-Path $Root 'maintenance-journal.json') -Force -ErrorAction Stop
 return $ready
}
function Repair-R17InterruptedMaintenance([string]$Root){
 $lock=Enter-R17MaintenanceTransaction $Root
 try{return Restore-R17MaintenanceCore $Root}finally{$lock.Dispose()}
}
function Invoke-R17FixtureUpgrade([string]$Root,[string]$Candidate,[string]$ExpectedActive){
 $lock=Enter-R17MaintenanceTransaction $Root
 try{
  $journal=Join-Path $Root 'maintenance-journal.json'
  if(Test-Path -LiteralPath $journal){throw 'Interrupted maintenance exists; do not retry before recovery.'}
  $current=Get-R17StoreSelection $Root
  if($null -eq $current -or $current.active -cne $ExpectedActive -or $Candidate -ceq $ExpectedActive){throw 'Unexpected current fixture release.'}
  $null=Assert-R17ReleaseContents (Get-R17ReleaseDirectory $Root $Candidate) $Candidate
  $t=Get-R17OwnedMaintenanceTask $Root;if($t.State -ne 'Running'){throw 'Original fixture worker not running.'}
  Write-R17FixtureMetadata $Root 'maintenance-journal.json' @{schema='fixture-maintenance-v1';old=$ExpectedActive;candidate=$Candidate}
  try{
   Stop-R17MaintenanceWorker $Root
   $null=Set-R17StoreRelease $Root $Candidate $ExpectedActive
   $ready=Start-R17MaintenanceWorker $Root $Candidate
   Remove-Item -LiteralPath $journal -Force -ErrorAction Stop
   return [pscustomobject]@{status='UPDATED';release=$Candidate;ready=$ready}
  }catch{
   # Without confirmed old readiness, preserve the journal and fail closed.
   try{$restored=Restore-R17MaintenanceCore $Root}catch{throw 'Update and recovery not confirmed. Inspect fixture journal; do not retry.'}
   return [pscustomobject]@{status='ROLLED_BACK';release=$ExpectedActive;ready=$restored}
  }
 }finally{$lock.Dispose()}
}
