#Requires -Version 5.1
# R17 generated metadata review only. No transport, reader, database, attendance or release.
Set-StrictMode -Version Latest
function Assert-R17CompletionRuntimeRelease { throw 'Generated metadata review only; runtime locked.' }
function Deny-R17CompletionReview { throw 'Completion not confirmed; no automatic retry.' }
function Test-R17ReceiptFields($Value,[string[]]$Fields) {
 if($null -eq $Value -or $Value -isnot [pscustomobject]){return $false}
 $names=@($Value.PSObject.Properties.Name)
 if($names.Count -ne $Fields.Count){return $false}
 foreach($name in $Fields){if($names -cnotcontains $name){return $false}}
 return $true
}
function Test-R17ReceiptUuid($Value) {
 return ($Value -is [string] -and $Value -cmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
}
function Convert-R17ReceiptStamp($Value) {
 if($Value -isnot [string] -or $Value -cnotmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$'){Deny-R17CompletionReview}
 try {
  $t=[DateTimeOffset]::ParseExact($Value,"yyyy-MM-dd'T'HH:mm:ss.fff'Z'",[Globalization.CultureInfo]::InvariantCulture,([Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal))
  if($t.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'",[Globalization.CultureInfo]::InvariantCulture) -cne $Value){Deny-R17CompletionReview}
  return $t.ToUnixTimeMilliseconds()
 } catch {Deny-R17CompletionReview}
}
function Test-R17ReceiptInteger($Value) {
 return (($Value -is [int] -or $Value -is [long]) -and $Value -ge -9007199254740991 -and $Value -le 9007199254740991)
}
function Confirm-R17GeneratedCompletionReceipt($Receipt,$Expected,$Now) {
 $ids=@('recognitionId','launchId','terminalId')
 if(-not(Test-R17ReceiptFields $Expected ($ids+@('result','issuedAt','expiresAt'))) -or $Expected.result -isnot [string] -or $Expected.result -cnotin @('one_match','no_match','ambiguous','cancelled')){Deny-R17CompletionReview}
 foreach($key in $ids){if(-not(Test-R17ReceiptUuid $Expected.$key)){Deny-R17CompletionReview}}
 foreach($v in @($Expected.issuedAt,$Expected.expiresAt,$Now)){if(-not(Test-R17ReceiptInteger $v)){Deny-R17CompletionReview}}
 if($Expected.issuedAt -gt $Now -or $Expected.expiresAt -le $Expected.issuedAt -or ($Expected.expiresAt-$Expected.issuedAt) -gt 60000){Deny-R17CompletionReview}
 $matched=$Expected.result -ceq 'one_match'
 $fields=$ids+@('outcome','attendanceRecorded','generatedOnly','completedAt')
 if($matched){$fields+=@('punchEventId','sessionId')}
 if(-not(Test-R17ReceiptFields $Receipt $fields)){Deny-R17CompletionReview}
 foreach($key in $ids){if(-not(Test-R17ReceiptUuid $Receipt.$key) -or $Receipt.$key -cne $Expected.$key){Deny-R17CompletionReview}}
 if($Receipt.generatedOnly -isnot [bool] -or -not $Receipt.generatedOnly -or $Receipt.attendanceRecorded -isnot [bool] -or $Receipt.outcome -isnot [string]){Deny-R17CompletionReview}
 $completed=Convert-R17ReceiptStamp $Receipt.completedAt
 if($completed -lt $Expected.issuedAt -or $completed -ge $Expected.expiresAt -or $completed -gt $Now){Deny-R17CompletionReview}
 $output=[ordered]@{reviewOnly=$true;recognitionId=$Receipt.recognitionId;launchId=$Receipt.launchId;terminalId=$Receipt.terminalId;outcome=$Receipt.outcome;completedAt=$Receipt.completedAt;attendanceRecorded=$Receipt.attendanceRecorded}
 if(-not $matched){
  if($Receipt.outcome -cne $Expected.result -or $Receipt.attendanceRecorded){Deny-R17CompletionReview}
 }elseif($Receipt.outcome -ceq 'duplicate_ignored'){
  if($Receipt.attendanceRecorded -or ($null -ne $Receipt.punchEventId -and -not(Test-R17ReceiptUuid $Receipt.punchEventId)) -or ($null -ne $Receipt.sessionId -and -not(Test-R17ReceiptUuid $Receipt.sessionId))){Deny-R17CompletionReview}
 }else{
  if($Receipt.outcome -cnotin @('clocked_in','clocked_out') -or -not $Receipt.attendanceRecorded -or -not(Test-R17ReceiptUuid $Receipt.punchEventId) -or -not(Test-R17ReceiptUuid $Receipt.sessionId)){Deny-R17CompletionReview}
  $output['punchEventId']=$Receipt.punchEventId;$output['sessionId']=$Receipt.sessionId
 }
 return [pscustomobject]$output
}
function Get-R17GeneratedCompletionClassification($Receipt,$Expected,$Now) {
 try {return [pscustomobject]@{state='confirmed';allowAutomaticRetry=$false;receipt=(Confirm-R17GeneratedCompletionReceipt $Receipt $Expected $Now)}}
 catch {return [pscustomobject]@{state='review_required';allowAutomaticRetry=$false}}
}
