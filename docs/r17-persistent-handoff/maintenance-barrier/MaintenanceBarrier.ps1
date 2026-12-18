#Requires -Version 5.1
# Versioned maintenance admission and drain review, fixture roots ONLY.
# No installed task/URI changes, worker/kiosk execution, or attendance.
Set-StrictMode -Version Latest
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'versioned-layout\InstallLayout.ps1')
function Get-R17BarrierPaths([string]$Root) {
 Assert-R17SplitFixture $Root
 $gate=Join-Path (Join-Path $Root 'UI') 'MaintenanceGate'
 return [pscustomobject]@{gate=$gate;activity=(Join-Path $gate 'activity.lock');request=(Join-Path $gate 'maintenance-request.json');coordinator=(Join-Path $Root 'maintenance-coordinator.lock')}
}
function Assert-R17BarrierFixture([string]$Root) {
 $p=Get-R17BarrierPaths $Root
 Assert-R17LayoutPlain $p.gate $Root
 Assert-R17LayoutPlain $p.activity $Root
 $f=Get-Item -LiteralPath $p.activity -Force -ErrorAction Stop
 if($f.PSIsContainer -or $f.Length -ne 0){throw 'Invalid maintenance activity file.'}
 return $p
}
function Initialize-R17BarrierFixture([string]$Root) {
 $p=Get-R17BarrierPaths $Root
 if(Test-Path -LiteralPath $p.gate -ErrorAction Stop){throw 'Existing maintenance gate; do not overwrite.'}
 $null=[IO.Directory]::CreateDirectory($p.gate)
 $f=[IO.FileStream]::new($p.activity,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
 $f.Dispose()
 $null=Assert-R17BarrierFixture $Root
}
function Enter-R17BarrierCoordinator([string]$Root) {
 $p=Assert-R17BarrierFixture $Root
 if(Test-Path -LiteralPath $p.coordinator -ErrorAction Stop){Assert-R17LayoutPlain $p.coordinator $Root}
 return [IO.FileStream]::new($p.coordinator,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}
function Enter-R17FixtureActivity([string]$Root) {
 # Future gate-aware UI must hold this for its entire life and the worker
 # must hold it for each complete in-flight operation, including cleanup.
 # The legacy flat UI/worker DO NOT participate and cannot use this proof.
 $p=Assert-R17BarrierFixture $Root
 if(Test-Path -LiteralPath $p.request -ErrorAction Stop){throw 'Maintenance pending; no new activity.'}
 $lease=$null
 try{
  $lease=[IO.FileStream]::new($p.activity,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
  # Close the admission race: if publication happened meanwhile, decline.
  # If publication occurs after this check, the exclusive drain waits for us.
  if(Test-Path -LiteralPath $p.request -ErrorAction Stop){throw 'Maintenance pending; no new activity.'}
  $result=$lease;$lease=$null
  return $result
 }finally{if($null -ne $lease){$lease.Dispose()}}
}
function Read-R17BarrierRequest([string]$Root) {
 $p=Assert-R17BarrierFixture $Root
 $r=Read-R17LayoutJson $p.request $Root 1024
 if(-not(Test-R17LayoutFields $r @('schema','transaction','old','candidate')) -or
  $r.schema -cne 'r17-maintenance-barrier-fixture-v1' -or
  $r.transaction -isnot [string] -or $r.transaction -cnotmatch '^[0-9a-f]{32}$' -or
  -not(Test-R17LayoutDigest $r.old) -or -not(Test-R17LayoutDigest $r.candidate) -or
  $r.old -ceq $r.candidate){throw 'Unknown maintenance request; refuse recovery.'}
 return $r
}
function Publish-R17BarrierFixtureRequest([string]$Root,[string]$ExpectedActive,[string]$Candidate) {
 $coordinator=Enter-R17BarrierCoordinator $Root
 $created=$false;$tmp=$null
 try{
  $p=Assert-R17BarrierFixture $Root
  if(Test-Path -LiteralPath $p.request -ErrorAction Stop){throw 'Maintenance already pending; do not retry.'}
  if(-not(Test-R17LayoutDigest $ExpectedActive) -or -not(Test-R17LayoutDigest $Candidate) -or $ExpectedActive -ceq $Candidate){throw 'Invalid requested release.'}
  $public=Join-Path $Root 'UI'
  if((Resolve-R17VersionedWorker $Root).digest -cne $ExpectedActive){throw 'Active release changed.'}
  $null=Assert-R17LayoutSide $Root $Candidate private
  $null=Assert-R17LayoutSide $public $Candidate public
  $id=[Guid]::NewGuid().ToString('N')
  $data=[Text.UTF8Encoding]::new($false).GetBytes(([ordered]@{schema='r17-maintenance-barrier-fixture-v1';transaction=$id;old=$ExpectedActive;candidate=$Candidate}|ConvertTo-Json -Compress))
  $tmp=Join-Path $p.gate ('request-'+$id+'.tmp')
  $f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough);$created=$true
  try{$f.Write($data,0,$data.Length);$f.Flush($true)}finally{$f.Dispose()}
  # No overwrite; a durable pending marker prevents admission after interruption.
  [IO.File]::Move($tmp,$p.request);$created=$false
  return (Read-R17BarrierRequest $Root)
 }finally{
  try{if($created -and $tmp -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force}}finally{$coordinator.Dispose()}
 }
}
function Open-R17FixtureExclusiveDrain([string]$Root,[string]$Transaction,[int]$TimeoutMs) {
 if($TimeoutMs -lt 100 -or $TimeoutMs -gt 30000){throw 'Invalid drain timeout.'}
 $p=Assert-R17BarrierFixture $Root
 $r=Read-R17BarrierRequest $Root
 if($r.transaction -cne $Transaction){throw 'Maintenance transaction changed.'}
 $sw=[Diagnostics.Stopwatch]::StartNew()
 while($sw.ElapsedMilliseconds -lt $TimeoutMs){
  $f=$null
  try{$f=[IO.FileStream]::new($p.activity,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)}
  catch [IO.IOException]{Start-Sleep -Milliseconds 50;continue}
  try{
   $confirmed=Read-R17BarrierRequest $Root
   if($confirmed.transaction -cne $r.transaction -or $confirmed.old -cne $r.old -or $confirmed.candidate -cne $r.candidate){throw 'Maintenance metadata changed.'}
   $result=$f;$f=$null;return $result
  }finally{if($null -ne $f){$f.Dispose()}}
 }
 throw 'Activity did not drain; pending marker preserved. Do not force stop.'
}
function Invoke-R17GateAwareFixtureSelection([string]$Root,[string]$Transaction,[int]$TimeoutMs=1000) {
 # Joins the new gate to the existing fixture split selector; no real install.
 # The pending marker cannot be cleared here, even if the selection succeeds.
 $coordinator=Enter-R17BarrierCoordinator $Root;$drain=$null
 try{
  $r=Read-R17BarrierRequest $Root
  if($r.transaction -cne $Transaction){throw 'Unknown maintenance transaction.'}
  $public=Join-Path $Root 'UI'
  if((Read-R17LayoutSelection $public).active -cne $r.old){throw 'Uncertain selector state; recover before retry.'}
  $drain=Open-R17FixtureExclusiveDrain $Root $Transaction $TimeoutMs
  $null=Set-R17SplitFixtureSelection $Root $r.candidate $r.old
  $selected=Read-R17LayoutSelection $public
  if($selected.active -cne $r.candidate -or $selected.previous -cne $r.old){throw 'Selection not confirmed.'}
  return 'SELECTED_REVIEW_ONLY_PENDING_READINESS'
 }finally{try{if($null -ne $drain){$drain.Dispose()}}finally{$coordinator.Dispose()}}
}
