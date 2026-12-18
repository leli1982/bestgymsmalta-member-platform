#Requires -Version 5.1
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'PublisherTrust.ps1')
$script:passed=0
function Check([bool]$Pass,[string]$Name){if(-not $Pass){throw "FAIL $Name"};$script:passed++;Write-Host "PASS $Name"}
function Reject([string]$Name,[scriptblock]$Action){$rejected=$false;try{$null=& $Action}catch{$rejected=$true};Check $rejected $Name}
function Clone-Observation($o){return ($o|ConvertTo-Json -Compress|ConvertFrom-Json)}
$status=Get-R17InstallerPublisherReleaseStatus
Check (-not $status.publisherTrustConfirmed -and -not $status.releaseAuthorized) 'real BGM publisher remains unapproved'
Reject 'UNC executable refused' {Get-R17PackagePublisherObservation '\\example.invalid\test.exe'}
Reject 'relative executable path refused' {Get-R17PackagePublisherObservation 'test.exe'}
Reject 'alternate data stream refused' {Get-R17PackagePublisherObservation 'C:\fixture.exe:other'}
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-PUBLISHER-FIXTURE-'+[Guid]::NewGuid().ToString('N'))
$created=$false
try{
 $null=[IO.Directory]::CreateDirectory($fixture);$created=$true
 $bad=Join-Path $fixture 'not-exe.exe';[IO.File]::WriteAllBytes($bad,[byte[]]::new(128))
 Reject 'non-MZ content rejected before signature lookup' {Get-R17PackagePublisherObservation $bad}
 $text=Join-Path $fixture 'not-exe.txt';[IO.File]::WriteAllText($text,'fixture only')
 Reject 'non-EXE extension rejected' {Get-R17PackagePublisherObservation $text}
 $unsigned=Join-Path $fixture 'unsigned-fixture.exe'
 $bytes=[byte[]]::new(128);$bytes[0]=77;$bytes[1]=90;[IO.File]::WriteAllBytes($unsigned,$bytes)
 $o=Get-R17PackagePublisherObservation $unsigned
 Check ($o.windowsStatus -cne 'Valid' -and -not $o.releaseAuthorized) 'unsigned inert fixture is not authorized'
 Check (-not(Test-R17PublisherEvidencePolicy $o $o.fileSha256 @('a'*64))) 'unsigned fixture rejected by policy'
 # An existing OS-validated executable supplies a fixture-only positive case.
 # Its observed pin is never a BGM publisher approval; no fixture is executed.
 $paths=@(
  (Join-Path $env:ProgramFiles 'dotnet\dotnet.exe'),
  (Join-Path $env:ProgramFiles 'nodejs\node.exe'),
  (Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'),
  (Join-Path $env:ProgramFiles 'Microsoft VS Code\Code.exe'),
  (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
 )
 foreach($name in @('dotnet.exe','node.exe','pwsh.exe','git.exe','msbuild.exe')){
  $cmd=Get-Command $name -CommandType Application -ErrorAction SilentlyContinue
  if($null -ne $cmd){$paths+=@($cmd|ForEach-Object {$_.Source})}
 }
 $good=$null;$source=$null
 foreach($candidate in ($paths|Select-Object -Unique)){
  if(-not $candidate -or -not(Test-Path -LiteralPath $candidate -PathType Leaf)){continue}
  try{
   $obs=Get-R17PackagePublisherObservation $candidate
   if($obs.windowsStatus -ceq 'Valid' -and $obs.signatureType -ceq 'Authenticode' -and $obs.explicitCodeSigningEku -and $obs.timestampCertificatePresent -and (Test-R17TrustDigest $obs.signerCertificateSha256)){
    $good=$obs;$source=$candidate;break
   }
  }catch{}
 }
 if($null -eq $good){throw 'No valid timestamped embedded-signature fixture found; positive verification not established.'}
 Check ($good.windowsStatus -ceq 'Valid' -and $good.signatureType -ceq 'Authenticode') 'Windows validates an actual embedded-signature fixture'
 Check ($good.explicitCodeSigningEku -and $good.timestampCertificatePresent) 'actual fixture code-signing purpose and timestamp observed'
 Check (-not $good.releaseAuthorized) 'valid signature is not BGM release authorization'
 $pin=$good.signerCertificateSha256;$digest=$good.fileSha256
 Check (Test-R17PublisherEvidencePolicy $good $digest @($pin)) 'fixture-only exact package and certificate comparison'
 Check (-not(Test-R17PublisherEvidencePolicy $good $digest @())) 'empty publisher approval rejected'
 Check (-not(Test-R17PublisherEvidencePolicy $good $digest @('not-a-pin'))) 'invalid publisher pin rejected'
 $different=if($pin -ceq ('a'*64)){'b'*64}else{'a'*64}
 Check (-not(Test-R17PublisherEvidencePolicy $good $digest @($different))) 'unknown publisher rejected'
 $wrongHash=if($digest -ceq ('a'*64)){'b'*64}else{'a'*64}
 Check (-not(Test-R17PublisherEvidencePolicy $good $wrongHash @($pin))) 'unexpected package hash rejected'
 $m=Clone-Observation $good;$m.signatureType='Catalog'
 Check (-not(Test-R17PublisherEvidencePolicy $m $digest @($pin))) 'catalog signature evidence rejected'
 $m=Clone-Observation $good;$m.windowsStatus='HashMismatch'
 Check (-not(Test-R17PublisherEvidencePolicy $m $digest @($pin))) 'invalid Windows signature status rejected'
 $m=Clone-Observation $good;$m.explicitCodeSigningEku=$false
 Check (-not(Test-R17PublisherEvidencePolicy $m $digest @($pin))) 'missing explicit code signing purpose rejected'
 $m=Clone-Observation $good;$m.timestampCertificatePresent=$false
 Check (-not(Test-R17PublisherEvidencePolicy $m $digest @($pin))) 'missing timestamp evidence rejected'
 $m=Clone-Observation $good;$m.timestampCertificatePresent='yes'
 Check (-not(Test-R17PublisherEvidencePolicy $m $digest @($pin))) 'nonboolean evidence rejected'
 $altered=Join-Path $fixture 'altered-fixture.exe'
 [IO.File]::Copy($source,$altered,$false)
 $f=[IO.FileStream]::new($altered,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 try{$f.Position=64;$v=$f.ReadByte();$f.Position=64;$f.WriteByte([byte]($v -bxor 1));$f.Flush($true)}finally{$f.Dispose()}
 $changed=Get-R17PackagePublisherObservation $altered
 Check ($changed.fileSha256 -cne $digest) 'actual altered bytes have a different exact digest'
 Check ($changed.windowsStatus -cne 'Valid') 'Windows rejects modified signed fixture'
 Check (-not(Test-R17PublisherEvidencePolicy $changed $digest @($pin))) 'altered signed package rejected'
 Check ((Get-R17PackagePublisherObservation $source).fileSha256 -ceq $digest) 'original fixture remains byte-identical'
}finally{if($created -and (Test-Path -LiteralPath $fixture)){Remove-Item -LiteralPath $fixture -Recurse -Force}}
Check (-not(Test-Path -LiteralPath $fixture)) 'fixture cleanup confirmed'
Write-Host "$script:passed NEW PUBLISHER EVIDENCE CHECKS PASSED. No BGM publisher or package approved, no installer execution."
