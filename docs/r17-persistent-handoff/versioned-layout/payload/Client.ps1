#Requires -Version 5.1
param([Parameter(Mandatory=$true,Position=0)][string]$LaunchUri)
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
# Direct entry into this versioned payload must not bypass the dispatcher lock.
throw 'Versioned R17 client runtime is not released.'
$publicRoot=Join-Path (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST') 'UI'
if([IO.Path]::GetDirectoryName($PSScriptRoot) -cne (Join-Path $publicRoot 'Releases') -or [IO.Path]::GetFileName($PSScriptRoot) -cnotmatch '^r17-[0-9a-f]{64}$'){throw 'Invalid versioned client directory.'}
. (Join-Path $PSScriptRoot 'ActivityAdmission.ps1')
if($LaunchUri -cnotmatch '^bgm-hu20-r17-test://handoff/([0-9a-f]{64})$'){exit 2};$ticket=$Matches[1];$LaunchUri=$null
$activity=$null;$pipe=$null;$bytes=$null;$shown=$false;$owned=$false;$mutex=[Threading.Mutex]::new($false,'Local\BGM_HU20_R17_HANDOFF_CLIENT')
try{
 # Hold admission for the complete UI lifetime, including direct entry and cleanup.
 try{$activity=Open-R17AdmissionLease $publicRoot}catch{return}
 $p=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent());if($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0){throw 'Use ordinary Windows session.'}
 try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){return}
 Add-Type -Path (Join-Path $PSScriptRoot 'Pipe.cs');. (Join-Path $PSScriptRoot 'Hu20-KioskDisplay.ps1')
 $pipe=[IO.Pipes.NamedPipeClientStream]::new('.',[BgmR17IsolatedPipe]::Name,([IO.Pipes.PipeAccessRights]::ReadWrite -bor [IO.Pipes.PipeAccessRights]::Synchronize -bor [IO.Pipes.PipeAccessRights]::ReadPermissions),[IO.Pipes.PipeOptions]::Asynchronous,[Security.Principal.TokenImpersonationLevel]::Identification,[IO.HandleInheritability]::None)
 $pipe.Connect(30000);if(-not [BgmR17IsolatedPipe]::IsService($pipe)){throw 'Invalid service owner.'}
 $bytes=[Text.Encoding]::ASCII.GetBytes($ticket);$pipe.Write($bytes,0,$bytes.Length);[Array]::Clear($bytes,0,$bytes.Length);$ticket=$null
 Initialize-Hu20KioskDisplay;$shown=$true;Set-Hu20KioskLocation -GymName 'SYNTHETIC HANDOFF - NO ATTENDANCE'
 $read=[BgmR17IsolatedPipe]::ReadFrame($pipe);$time=[Diagnostics.Stopwatch]::StartNew();while(-not $read.IsCompleted -and $time.Elapsed.TotalSeconds -lt 35){Assert-Hu20KioskDisplay;Start-Sleep -Milliseconds 50}
 if(-not $read.IsCompleted){throw 'Handoff response not confirmed.'};$r=$read.GetAwaiter().GetResult()|ConvertFrom-Json
 if($r.kind -cne 'handoff' -or $r.syntheticOnly -isnot [bool] -or -not $r.syntheticOnly -or [string]$r.receiptId -cnotmatch '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'){throw 'Handoff response not confirmed.'}
 foreach($f in @('physicalCapture','productionRelease','attendancePersisted')){if($r.$f -isnot [bool] -or $r.$f){throw 'Unsafe response.'}}
 Show-Hu20KioskStatus -State handoff_pass;Wait-Hu20KioskUi -Milliseconds 3500
}catch{if($shown){try{Show-Hu20KioskStatus -State error;Wait-Hu20KioskUi -Milliseconds 2500}catch{}}else{Add-Type -AssemblyName System.Windows.Forms;[void][Windows.Forms.MessageBox]::Show('Synthetic TEST handoff not confirmed. Do not retry an uncertain result.','BGM R17 TEST')}}
finally{try{if($null -ne $bytes){[Array]::Clear($bytes,0,$bytes.Length)};if($null -ne $pipe){$pipe.Dispose()};if($shown){try{Close-Hu20KioskDisplay}catch{}};if($owned){$mutex.ReleaseMutex()};$mutex.Dispose();$ticket=$null}finally{if($null -ne $activity){$activity.Dispose()}}}
