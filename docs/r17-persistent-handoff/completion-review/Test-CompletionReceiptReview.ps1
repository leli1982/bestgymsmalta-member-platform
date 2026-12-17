#Requires -Version 5.1
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'CompletionReceiptReview.ps1')
$fixtures=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'generated-metadata-fixtures.json') -Raw | ConvertFrom-Json
$count=0
foreach($case in @($fixtures)){
 $actual=Get-R17GeneratedCompletionClassification $case.receipt $case.expected $case.now
 if($actual.state -cne $case.state -or $actual.allowAutomaticRetry -isnot [bool] -or $actual.allowAutomaticRetry){throw ('FAIL: '+$case.name+' state='+$actual.state)}
 if($case.state -ceq 'confirmed'){
  $confirmed=$actual.receipt
  if($confirmed.outcome -cne $case.outcome -or $confirmed.attendanceRecorded -ne $case.attendanceRecorded -or $confirmed.recognitionId -cne $case.expected.recognitionId -or $confirmed.launchId -cne $case.expected.launchId -or $confirmed.terminalId -cne $case.expected.terminalId){throw ('FAIL: '+$case.name+' receipt')}
  if(($confirmed.PSObject.Properties.Name -ccontains 'punchEventId') -ne $case.eventIdsIncluded){throw ('FAIL: '+$case.name+' event exposure')}
 }
 $count++;Write-Host ('PASS: '+$case.name)
}
$locked=$false;try{Assert-R17CompletionRuntimeRelease}catch{$locked=$true};if(-not $locked){throw 'Runtime lock not confirmed'}
Write-Host ('PASS: '+$count+' shared generated metadata fixtures; runtime locked.')
