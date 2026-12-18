#Requires -Version 5.1
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'InstalledOwnership.ps1')
$c=Get-R17OwnershipContract
$count=0
function Check([bool]$Pass,[string]$Label){
 if(-not $Pass){throw "FAIL $Label"}
 $script:count++;Write-Host "PASS $Label"
}
function New-TaskFixture{
 [pscustomobject]@{
  TaskName=$c.taskName;TaskPath='\';Description='BGM R17 non-biometric synthetic handoff only';State='Running';
  Actions=@([pscustomobject]@{Execute=$c.executable;Arguments=$c.arguments;WorkingDirectory=$c.workingDirectory});
  Principal=[pscustomobject]@{UserId='S-1-5-19';LogonType='ServiceAccount';RunLevel='Limited'};
  Triggers=@([pscustomobject]@{CimClass=[pscustomobject]@{CimClassName='MSFT_TaskBootTrigger'};Enabled=$true});
  Settings=[pscustomobject]@{ExecutionTimeLimit='PT0S';MultipleInstances='IgnoreNew';RestartCount=3;RestartInterval='PT1M';StartWhenAvailable=$true;DisallowStartIfOnBatteries=$false;StopIfGoingOnBatteries=$false;Enabled=$true}
 }
}
Check (Test-R17OwnedTaskMetadata (New-TaskFixture) $c) 'exact owned task'
foreach($arg in @(Get-R17ExpectedTaskArguments $c)){
 $t=New-TaskFixture;$t.Actions[0].Arguments=$arg
 Check (Test-R17OwnedTaskMetadata $t $c) 'trusted exact bootstrap newline profile'
}
$t=New-TaskFixture;$t.Actions[0].Arguments+=' '
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'changed bootstrap rejected'
$t=New-TaskFixture;$t.TaskName='BGM-HU20-ISOLATED-TEST'
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'V11.1 task rejected'
$t=New-TaskFixture;$t.Principal.UserId='SYSTEM'
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'wrong identity rejected'
$t=New-TaskFixture;$t.Principal.RunLevel='Highest'
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'elevated task rejected'
$t=New-TaskFixture;$t.Actions+=@($t.Actions[0])
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'extra task action rejected'
$t=New-TaskFixture;$t.Triggers[0].Enabled=$false
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'modified boot trigger rejected'
$t=New-TaskFixture;$t.Settings.RestartCount=1
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'modified restart contract rejected'
$t=New-TaskFixture;$t.State='Queued'
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'queued task rejected'
$t=New-TaskFixture;$t.State='Disabled'
Check (-not(Test-R17OwnedTaskMetadata $t $c)) 'inconsistent disabled state rejected'
$t.Settings.Enabled=$false
Check (Test-R17OwnedTaskMetadata $t $c) 'owned disabled task metadata only'
Check (-not(Test-R17OwnedTaskMetadata $null $c)) 'absent task rejected'

$path='Software\BGM-R17-Ownership-FIXTURE-'+[Guid]::NewGuid().ToString('N')
$base=[Microsoft.Win32.Registry]::CurrentUser
$fixture=$null;$protocol=$null;$cmd=$null
try{
 $fixture=$base.CreateSubKey($path)
 $protocol=$fixture.CreateSubKey('protocol')
 $kind=[Microsoft.Win32.RegistryValueKind]::String
 $protocol.SetValue('','URL:BGM R17 SYNTHETIC HANDOFF',$kind)
 $protocol.SetValue('URL Protocol','',$kind)
 $cmd=$protocol.CreateSubKey('shell\open\command')
 $cmd.SetValue('',$c.uriCommand,$kind)
 Check (Test-R17OwnedProtocolKey $protocol $c) 'exact owned protocol shape'
 $cmd.SetValue('',$c.uriCommand+' ',$kind)
 Check (-not(Test-R17OwnedProtocolKey $protocol $c)) 'changed handler rejected'
 $cmd.SetValue('',$c.uriCommand,[Microsoft.Win32.RegistryValueKind]::ExpandString)
 Check (-not(Test-R17OwnedProtocolKey $protocol $c)) 'expandable handler rejected'
 $cmd.SetValue('',$c.uriCommand,$kind)
 $cmd.SetValue('DelegateExecute','unknown',$kind)
 Check (-not(Test-R17OwnedProtocolKey $protocol $c)) 'extra handler rejected'
 $cmd.DeleteValue('DelegateExecute')
 $protocol.DeleteValue('URL Protocol')
 Check (-not(Test-R17OwnedProtocolKey $protocol $c)) 'missing URL flag rejected'
 $protocol.SetValue('URL Protocol','',$kind)
 $k=$protocol.CreateSubKey('unexpected');$k.Dispose()
 Check (-not(Test-R17OwnedProtocolKey $protocol $c)) 'unknown protocol subtree rejected'
 Check (-not(Test-R17LoadedUserProtocolOverride $fixture)) 'no fixture per-user override'
 $k=$fixture.CreateSubKey('S-1-5-21-1-2-3-1000\Software\Classes\bgm-hu20-r17-test');$k.Dispose()
 Check (Test-R17LoadedUserProtocolOverride $fixture) 'per-user classes override detected'
 $fixture.DeleteSubKeyTree('S-1-5-21-1-2-3-1000')
 $k=$fixture.CreateSubKey('S-1-5-21-1-2-3-1000_Classes\bgm-hu20-r17-test');$k.Dispose()
 Check (Test-R17LoadedUserProtocolOverride $fixture) 'loaded classes hive override detected'
}finally{
 foreach($k in @($cmd,$protocol,$fixture)){if($null -ne $k){$k.Dispose()}}
 $base.DeleteSubKeyTree($path,$false)
}
$deleted=$base.OpenSubKey($path,$false)
if($null -ne $deleted){$deleted.Dispose();throw 'Fixture cleanup not confirmed.'}
Check $true 'disposable registry fixture cleaned'
# This workflow must never examine an actual installed root.
if(Test-Path -LiteralPath $c.root){throw 'Unexpected installed root on CI; refuse inspection.'}
$r=Get-R17InstalledOwnershipReadOnly
Check ($r.status -ceq 'UNCONFIRMED' -and -not $r.migrationAllowed -and -not $r.quiescenceConfirmed -and -not $r.publisherTrustConfirmed) 'absent install never authorizes migration'
Write-Host "$count NEW OWNERSHIP CHECKS PASSED. No actual installed task, URI, backend or runtime changes."
