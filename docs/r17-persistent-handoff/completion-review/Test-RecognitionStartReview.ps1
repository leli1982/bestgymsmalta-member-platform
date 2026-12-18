#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'RecognitionStartReview.ps1')
$decoded=Get-Content -Raw (Join-Path $PSScriptRoot 'recognition-start.fixtures.json') | ConvertFrom-Json
# Windows PowerShell returns a JSON array as one pipeline object. Enumerate it explicitly.
$cases=@($decoded)
if($cases.Count -ne 19){throw 'Unexpected generated fixture count'}
$passed=0
foreach($case in $cases){
 $accepted=$false;$start=$null
 try{$start=Get-R17GeneratedRecognitionStart $case.metadata $case.binding $case.serverObservedAt;$accepted=$true}catch{}
 if($accepted -ne $case.accept){throw ('Unexpected start classification: '+$case.name)}
 if($accepted){
  $expected=New-R17GeneratedCompletionExpected $start 'no_match'
  if($expected.recognitionId -cne $case.metadata.recognitionId -or $expected.launchId -cne $case.binding.launchId -or $expected.terminalId -cne $case.binding.terminalId -or $expected.issuedAt -ne (Convert-R17ReceiptStamp $case.metadata.issuedAt) -or $expected.expiresAt -ne (Convert-R17ReceiptStamp $case.metadata.expiresAt)){throw ('Incorrect protected context: '+$case.name)}
  $receipt=[pscustomobject]@{recognitionId=$expected.recognitionId;launchId=$expected.launchId;terminalId=$expected.terminalId;outcome='no_match';attendanceRecorded=$false;generatedOnly=$true;completedAt=$case.metadata.issuedAt}
  $direct=Get-R17GeneratedCompletionClassification $receipt $expected (Convert-R17ReceiptStamp $case.serverObservedAt)
  $late=Get-R17GeneratedCompletionClassification $receipt $expected ($expected.expiresAt+60000)
  if($direct.state -cne 'confirmed' -or $late.state -cne 'confirmed' -or $direct.allowAutomaticRetry -or $late.allowAutomaticRetry){throw ('Receipt compatibility failed: '+$case.name)}
  $receipt.recognitionId='10000000-0000-4000-8000-000000000004'
  if((Get-R17GeneratedCompletionClassification $receipt $expected (Convert-R17ReceiptStamp $case.serverObservedAt)).state -cne 'review_required'){throw ('Mismatched receipt accepted: '+$case.name)}
 }
 $passed++
}
$first=$cases[0]
$s=Get-R17GeneratedRecognitionStart $first.metadata $first.binding $first.serverObservedAt
$invalidRejected=$false
try{New-R17GeneratedCompletionExpected $s 'guessed'|Out-Null}catch{$invalidRejected=$true}
if(-not $invalidRejected){throw 'Invalid result accepted'}
$s.expiresAt=$s.issuedAt
$invalidRejected=$false
try{New-R17GeneratedCompletionExpected $s 'cancelled'|Out-Null}catch{$invalidRejected=$true}
if(-not $invalidRejected){throw 'Invalid window accepted'}
$locked=$false
try{Assert-R17RecognitionStartRuntimeRelease}catch{$locked=$true}
if(-not $locked){throw 'Runtime unexpectedly enabled'}
Write-Output ("PASS: $passed shared generated metadata start cases, completion compatibility, invalid context and runtime lock.")
