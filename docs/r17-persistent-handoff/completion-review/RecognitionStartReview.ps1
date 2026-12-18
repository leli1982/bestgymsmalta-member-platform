#Requires -Version 5.1
# Generated metadata only. No transport, roster access, driver, attendance, or release.
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'CompletionReceiptReview.ps1')
function Assert-R17RecognitionStartRuntimeRelease { throw 'Generated metadata review only; runtime locked.' }
function Deny-R17RecognitionStartReview { throw 'Recognition start not confirmed; no automatic retry.' }
function Test-R17StartFields($Value,[string[]]$Fields) {
 if(-not(Test-R17ReceiptFields $Value $Fields)){return $false}
 foreach($n in $Fields){if($Value.PSObject.Properties[$n] -isnot [System.Management.Automation.PSNoteProperty]){return $false}}
 return $true
}
function Test-R17StartWindow($Issued,$Expires) {
 return ((Test-R17ReceiptInteger $Issued) -and (Test-R17ReceiptInteger $Expires) -and $Expires -gt $Issued -and ($Expires-$Issued) -le 60000)
}
function Get-R17GeneratedRecognitionStart($Metadata,$ProtectedBinding,$ServerObservedAt) {
 $ids=@('recognitionId','launchId','terminalId')
 if(-not(Test-R17StartFields $Metadata ($ids+@('issuedAt','expiresAt'))) -or -not(Test-R17StartFields $ProtectedBinding @('launchId','terminalId'))){Deny-R17RecognitionStartReview}
 foreach($key in $ids){if(-not(Test-R17ReceiptUuid $Metadata.$key)){Deny-R17RecognitionStartReview}}
 foreach($key in @('launchId','terminalId')){if(-not(Test-R17ReceiptUuid $ProtectedBinding.$key) -or $Metadata.$key -cne $ProtectedBinding.$key){Deny-R17RecognitionStartReview}}
 $issued=Convert-R17ReceiptStamp $Metadata.issuedAt
 $expires=Convert-R17ReceiptStamp $Metadata.expiresAt
 $observed=Convert-R17ReceiptStamp $ServerObservedAt
 if(-not(Test-R17StartWindow $issued $expires) -or $observed -lt $issued -or $observed -ge $expires){Deny-R17RecognitionStartReview}
 return [pscustomobject][ordered]@{reviewOnly=$true;recognitionId=$Metadata.recognitionId;launchId=$Metadata.launchId;terminalId=$Metadata.terminalId;issuedAt=$issued;expiresAt=$expires}
}
function New-R17GeneratedCompletionExpected($ProtectedStart,$Result) {
 $ids=@('recognitionId','launchId','terminalId')
 if(-not(Test-R17StartFields $ProtectedStart (@('reviewOnly')+$ids+@('issuedAt','expiresAt'))) -or $ProtectedStart.reviewOnly -isnot [bool] -or -not $ProtectedStart.reviewOnly -or $Result -isnot [string] -or $Result -cnotin @('one_match','no_match','ambiguous','cancelled')){Deny-R17RecognitionStartReview}
 foreach($key in $ids){if(-not(Test-R17ReceiptUuid $ProtectedStart.$key)){Deny-R17RecognitionStartReview}}
 if(-not(Test-R17StartWindow $ProtectedStart.issuedAt $ProtectedStart.expiresAt)){Deny-R17RecognitionStartReview}
 return [pscustomobject][ordered]@{recognitionId=$ProtectedStart.recognitionId;launchId=$ProtectedStart.launchId;terminalId=$ProtectedStart.terminalId;result=$Result;issuedAt=$ProtectedStart.issuedAt;expiresAt=$ProtectedStart.expiresAt}
}
