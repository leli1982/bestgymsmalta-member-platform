#Requires -Version 5.1
# Read-only ownership preflight for the existing R17 synthetic installer.
# Never opens a pipe, reads protected State/registration, contacts a backend,
# changes a task/URI, or grants migration/runtime authorization.
Set-StrictMode -Version Latest
$script:R17TrustedStartupSource=Join-Path (Split-Path -Parent $PSScriptRoot) 'windows\Startup.ps1'
$script:R17TrustedStartupPins=@(
 'db65a007ef8c417cc7021757c8aefc426dc8b7f4d22cd42061babd8560215d62',
 '51766732e0b636606f60b294357ac33a8a899be01f25e407f72605db69eeafa1'
)
function Get-R17OwnershipContract {
 # Only load the already reviewed, pinned startup source; never execute installed code.
 $hash=(Get-FileHash -LiteralPath $script:R17TrustedStartupSource -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
 if($hash -cnotin $script:R17TrustedStartupPins){throw 'Trusted startup source mismatch.'}
 . $script:R17TrustedStartupSource
 $c=Get-R17NativeStartupContract
 if(-not $c.syntheticOnly){throw 'Not the synthetic startup contract.'}
 return $c
}
function Get-R17ExpectedTaskArguments($Contract) {
 # Construct both exact known newline variants from trusted static source.
 $m=[regex]::Match($Contract.arguments,'\A(?<prefix>.* -EncodedCommand )(?<body>[A-Za-z0-9+/=]+)\z')
 if(-not $m.Success){throw 'Invalid trusted bootstrap contract.'}
 $body=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($m.Groups['body'].Value))
 $newline=[string][char]10;$crlf=([string][char]13)+$newline
 $lf=$body.Replace($crlf,$newline)
 $prefix=$m.Groups['prefix'].Value
 return @($Contract.arguments,($prefix+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($lf))),($prefix+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($lf.Replace($newline,$crlf)))))|Select-Object -Unique
}
function Test-R17OwnedTaskMetadata($Task,$Contract) {
 try{
  if($null -eq $Task){return $false}
  $a=@($Task.Actions);$tr=@($Task.Triggers);$s=$Task.Settings
  if($Task.TaskName -cne $Contract.taskName -or $Task.TaskPath -cne '\' -or
      $Task.Description -cne 'BGM R17 non-biometric synthetic handoff only' -or
      $a.Count -ne 1 -or $a[0].Execute -ine $Contract.executable -or
      $a[0].Arguments -cnotin @(Get-R17ExpectedTaskArguments $Contract) -or
      $a[0].WorkingDirectory -ine $Contract.workingDirectory -or
      $Task.Principal.UserId -notin @('NT AUTHORITY\LOCAL SERVICE','LOCAL SERVICE','S-1-5-19') -or
      [string]$Task.Principal.LogonType -ne 'ServiceAccount' -or [string]$Task.Principal.RunLevel -ne 'Limited' -or
      $tr.Count -ne 1 -or $tr[0].CimClass.CimClassName -ne 'MSFT_TaskBootTrigger' -or $tr[0].Enabled -ne $true -or
      [string]$s.ExecutionTimeLimit -notin @('PT0S','PT0H0M0S') -or
      [string]$s.MultipleInstances -ne 'IgnoreNew' -or $s.RestartCount -ne 3 -or
      [string]$s.RestartInterval -notin @('PT1M','PT1M0S','PT0H1M0S') -or
      $s.StartWhenAvailable -ne $true -or $s.DisallowStartIfOnBatteries -ne $false -or
      $s.StopIfGoingOnBatteries -ne $false){return $false}
  if([string]$Task.State -notin @('Ready','Running','Disabled')){return $false}
  if(([string]$Task.State -eq 'Disabled') -ne ($s.Enabled -eq $false)){return $false}
  return $true
 }catch{return $false}
}
function Test-R17ExactRegistryNames($Actual,$Expected){
 $a=@($Actual);$e=@($Expected)
 if($a.Count -ne $e.Count){return $false}
 foreach($n in $e){if($a -notcontains $n){return $false}}
 return $true
}
function Test-R17OwnedProtocolKey([Microsoft.Win32.RegistryKey]$Key,$Contract) {
 if($null -eq $Key){return $false}
 $shell=$null;$open=$null;$cmd=$null
 try{
  $kind=[Microsoft.Win32.RegistryValueKind]::String
  $raw=[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
  if(-not(Test-R17ExactRegistryNames ($Key.GetValueNames()) @('','URL Protocol')) -or
     -not(Test-R17ExactRegistryNames ($Key.GetSubKeyNames()) @('shell')) -or
     $Key.GetValueKind('') -ne $kind -or $Key.GetValueKind('URL Protocol') -ne $kind -or
     $Key.GetValue('',$null,$raw) -cne 'URL:BGM R17 SYNTHETIC HANDOFF' -or
     $Key.GetValue('URL Protocol',$null,$raw) -cne ''){return $false}
  $shell=$Key.OpenSubKey('shell',$false)
  if($null -eq $shell -or $shell.ValueCount -ne 0 -or -not(Test-R17ExactRegistryNames ($shell.GetSubKeyNames()) @('open'))){return $false}
  $open=$shell.OpenSubKey('open',$false)
  if($null -eq $open -or $open.ValueCount -ne 0 -or -not(Test-R17ExactRegistryNames ($open.GetSubKeyNames()) @('command'))){return $false}
  $cmd=$open.OpenSubKey('command',$false)
  if($null -eq $cmd -or $cmd.SubKeyCount -ne 0 -or -not(Test-R17ExactRegistryNames ($cmd.GetValueNames()) @('')) -or
      $cmd.GetValueKind('') -ne $kind -or $cmd.GetValue('',$null,$raw) -cne $Contract.uriCommand){return $false}
  return $true
 }catch{return $false}finally{foreach($k in @($cmd,$open,$shell)){if($null -ne $k){$k.Dispose()}}}
}
function Test-R17LoadedUserProtocolOverride([Microsoft.Win32.RegistryKey]$Users) {
 # Inspect both loaded per-user class layouts. Missing/unloaded profiles are
 # not proven clean. No profile names or registry values are returned.
 foreach($sid in $Users.GetSubKeyNames()){
  if($sid -notmatch '\AS-1-(?:\d+-)+\d+(?:_Classes)?\z'){continue}
  $relative=if($sid.EndsWith('_Classes',[StringComparison]::OrdinalIgnoreCase)){"$sid\bgm-hu20-r17-test"}else{"$sid\Software\Classes\bgm-hu20-r17-test"}
  $key=$Users.OpenSubKey($relative,$false)
  if($null -ne $key){$key.Dispose();return $true}
 }
 return $false
}
function Get-R17InstalledOwnershipReadOnly {
 # Fixed R17 TEST identity only. Not a claim that absence of a loaded
 # override prevents direct UI invocation or that no handoff is in flight.
 $hk=$null;$users=$null;$key=$null
 $result=[ordered]@{status='UNCONFIRMED';taskState='Unknown';taskOwned=$false;protocolOwned=$false;loadedUserOverride=$null;quiescenceConfirmed=$false;publisherTrustConfirmed=$false;migrationAllowed=$false}
 try{
  if(-not [Environment]::Is64BitProcess){return [pscustomobject]$result}
  $c=Get-R17OwnershipContract
  foreach($p in @((Split-Path -Parent $c.root),$c.root)){
   $d=Get-Item -LiteralPath $p -Force -ErrorAction Stop
   if(-not $d.PSIsContainer -or ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){return [pscustomobject]$result}
  }
  $marker=Join-Path $c.root 'synthetic-handoff-install.txt';$startup=Join-Path $c.root 'Startup.ps1'
  foreach($p in @($marker,$startup)){
   $f=Get-Item -LiteralPath $p -Force -ErrorAction Stop
   if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){return [pscustomobject]$result}
  }
  if((Get-Item -LiteralPath $marker).Length -gt 128 -or [IO.File]::ReadAllText($marker) -cne 'BGM-R17-PERSISTENT-SYNTHETIC-HANDOFF-V1' -or
      (Get-Item -LiteralPath $startup).Length -gt 65536 -or (Get-FileHash -LiteralPath $startup -Algorithm SHA256).Hash.ToLowerInvariant() -cnotin $script:R17TrustedStartupPins){return [pscustomobject]$result}
  $t=Get-ScheduledTask -TaskName $c.taskName -TaskPath '\' -ErrorAction Stop
  $result.taskOwned=Test-R17OwnedTaskMetadata $t $c
  if($result.taskOwned){$result.taskState=[string]$t.State}
  $hk=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine,[Microsoft.Win32.RegistryView]::Registry64)
  $key=$hk.OpenSubKey('SOFTWARE\Classes\bgm-hu20-r17-test',$false)
  $result.protocolOwned=Test-R17OwnedProtocolKey $key $c
  $users=[Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::Users,[Microsoft.Win32.RegistryView]::Registry64)
  $result.loadedUserOverride=Test-R17LoadedUserProtocolOverride $users
  if($result.taskOwned -and $result.protocolOwned -and $result.loadedUserOverride -eq $false){$result.status='OWNERSHIP_OBSERVED_ONLY'}
 }catch{# No exception strings, command lines or sensitive device data returned.
 }finally{foreach($k in @($key,$users,$hk)){if($null -ne $k){$k.Dispose()}}}
 return [pscustomobject]$result
}
