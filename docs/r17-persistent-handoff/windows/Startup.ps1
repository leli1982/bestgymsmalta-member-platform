#Requires -Version 5.1
# RELEASE-LOCKED persistent R17 startup contract. No task registration or execution here.
# Derived from native proof V3, whose exact source is preserved in NativeProofV3.
Set-StrictMode -Version Latest
function Get-R17NativeStartupContract {
    $root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST'
    $ps=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    # The static bootstrap records startup failure before loading the broker script.
    # RemoteSigned is process-scoped; system and domain policy continue to take precedence.
    $bootstrap=@'
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
$root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST'
$state=Join-Path $root 'State';$log=Join-Path $state 'worker.log'
try {
 if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-19' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0 -or -not [Environment]::Is64BitProcess){throw 'Wrong service identity'}
 foreach($p in @($root,$state)){ $item=Get-Item -LiteralPath $p -Force;if(-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid startup directory.'} }
 if(Test-Path -LiteralPath $log){$item=Get-Item -LiteralPath $log -Force;if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid startup log.'}}
 $env:TEMP=$state;$env:TMP=$state
 # Keep diagnostics bounded and free of tickets, credentials, roster or attendance data.
 [IO.File]::WriteAllText($log,('BOOTSTRAP: policy='+[string](Get-ExecutionPolicy)+'; identity=S-1-5-19'+[Environment]::NewLine),[Text.UTF8Encoding]::new($false))
 $env:BGM_R17_STARTUP_NONCE=[Guid]::NewGuid().ToString('N')
 & (Join-Path $root 'PersistentHandoffWorker.ps1')
 exit 0
} catch {
 try{[IO.File]::AppendAllText($log,('BOOTSTRAP ERROR: '+$_.Exception.GetType().FullName+'; HRESULT='+('0x{0:X8}' -f $_.Exception.HResult)+[Environment]::NewLine))}catch{}
 exit 34
}
'@
    $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($bootstrap))
    return [pscustomobject]@{
        root=$root;taskName='BGM-HU20-R17-ISOLATED-TEST';registryPath='HKLM:\SOFTWARE\Classes\bgm-hu20-r17-test';
        executable=$ps;arguments=('-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned -EncodedCommand '+$encoded);
        workingDirectory=$root;principal='NT AUTHORITY\LOCAL SERVICE';logonType='ServiceAccount';runLevel='Limited';
        uriCommand=('"'+$ps+'" -NoLogo -NoProfile -NonInteractive -STA -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "'+(Join-Path $root 'UI\Client.ps1')+'" "%1"');
        syntheticOnly=$true
    }
}
function Write-R17StartupReady {
    # Only the protected worker can publish readiness. The caller must first create and
    # start waiting on the pipe. This marker is never a substitute for authenticating it.
    if([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-19' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0 -or -not [Environment]::Is64BitProcess -or $env:BGM_R17_STARTUP_NONCE -cnotmatch '^[0-9a-f]{32}$'){throw 'Invalid R17 startup identity.'}
    $root=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST'
    $state=Join-Path $root 'State';$dir=Get-Item -LiteralPath $state -Force
    if(-not $dir.PSIsContainer -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid R17 startup state.'}
    $path=Join-Path $state 'worker-ready.json';$tmp=Join-Path $state ('worker-ready-'+$env:BGM_R17_STARTUP_NONCE+'.tmp')
    $proc=[Diagnostics.Process]::GetCurrentProcess()
    $payload=@{version=1;state='listening';pid=$proc.Id;processStartTicks=$proc.StartTime.ToUniversalTime().Ticks.ToString([Globalization.CultureInfo]::InvariantCulture);startupNonce=$env:BGM_R17_STARTUP_NONCE;publishedUtc=[DateTimeOffset]::UtcNow.ToString('o');physicalCapture=$false;productionRelease=$false}
    $bytes=[Text.UTF8Encoding]::new($false).GetBytes(($payload|ConvertTo-Json -Compress));$created=$false
    try{
        $f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough);$created=$true
        try{$f.Write($bytes,0,$bytes.Length);$f.Flush($true)}finally{$f.Dispose()}
        if(Test-Path -LiteralPath $path){$item=Get-Item -LiteralPath $path -Force;if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid previous ready marker.'};[IO.File]::Replace($tmp,$path,[NullString]::Value)}else{[IO.File]::Move($tmp,$path)}
        $created=$false
    }finally{if($created -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force -ErrorAction Stop};[Array]::Clear($bytes,0,$bytes.Length);$proc.Dispose()}
}
function Test-R17FreshStartupReady([DateTimeOffset]$StartedAfter) {
    # Read-only installer preflight. A stale marker or stopped PID cannot pass.
    # The final Windows acceptance must ALSO prove Local Service pipe ownership and a URI round trip.
    $contract=Get-R17NativeStartupContract;$path=Join-Path $contract.root 'State\worker-ready.json';$p=$null
    try{
        $item=Get-Item -LiteralPath $path -Force
        if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 1024){return $false}
        $r=Get-Content -LiteralPath $path -Raw|ConvertFrom-Json
        if($r.version -ne 1 -or $r.state -cne 'listening' -or [string]$r.startupNonce -cnotmatch '^[0-9a-f]{32}$' -or $r.physicalCapture -isnot [bool] -or $r.physicalCapture -or $r.productionRelease -isnot [bool] -or $r.productionRelease){return $false}
        $published=[DateTimeOffset]::ParseExact([string]$r.publishedUtc,'o',[Globalization.CultureInfo]::InvariantCulture)
        if($published -lt $StartedAfter -or $published -gt [DateTimeOffset]::UtcNow){return $false}
        $p=Get-Process -Id ([int]$r.pid) -ErrorAction Stop
        if($p.SessionId -ne 0 -or $p.Path -ine $contract.executable -or $p.StartTime.ToUniversalTime().Ticks.ToString([Globalization.CultureInfo]::InvariantCulture) -cne [string]$r.processStartTicks -or [DateTimeOffset]$p.StartTime -lt $StartedAfter -or [DateTimeOffset]$p.StartTime -gt $published){return $false}
        # Task state must match the current startup. This check is not an installation authorization.
        $t=Get-ScheduledTask -TaskName $contract.taskName -TaskPath '\' -ErrorAction Stop
        $a=@($t.Actions)
        return ($t.State -eq 'Running' -and $a.Count -eq 1 -and $a[0].Execute -ieq $contract.executable -and $a[0].Arguments -ceq $contract.arguments -and $a[0].WorkingDirectory -ieq $contract.workingDirectory -and $t.Principal.UserId -in @('NT AUTHORITY\LOCAL SERVICE','LOCAL SERVICE','S-1-5-19') -and [string]$t.Principal.LogonType -eq 'ServiceAccount' -and [string]$t.Principal.RunLevel -eq 'Limited')
    }catch{return $false}finally{if($null -ne $p){$p.Dispose()}}
}
function Wait-R17StartupReady([DateTimeOffset]$StartedAfter) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while($timer.Elapsed.TotalSeconds -lt 75){if(Test-R17FreshStartupReady $StartedAfter){return $true};Start-Sleep -Milliseconds 500}
    return $false
}
