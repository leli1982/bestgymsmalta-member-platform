#Requires -Version 5.1
# Shared gate-aware payload source; review-only fixture admission.
# Runtime on the actual installed root is still expressly locked.
Set-StrictMode -Version Latest
function Assert-R17AdmissionPlain([string]$Path,[string]$Boundary) {
 $p=[IO.Path]::GetFullPath($Path)
 $b=[IO.Path]::GetFullPath($Boundary).TrimEnd('\')
 if($p -ine $b -and -not $p.StartsWith($b+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid admission path.'}
 while($true){
  $item=Get-Item -LiteralPath $p -Force -ErrorAction Stop
  if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Admission reparse point rejected.'}
  if($p -ieq $b){break}
  $p=[IO.Path]::GetDirectoryName($p);if(-not $p){throw 'Admission boundary not reached.'}
 }
}
function Open-R17AdmissionLease([string]$PublicRoot) {
 $public=[IO.Path]::GetFullPath($PublicRoot).TrimEnd('\')
 $installed=Join-Path (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST') 'UI'
 if($public -ieq $installed){throw 'Actual R17 maintenance admission remains release-locked.'}
 # No other on-disk root may be inspected or leased by this review candidate.
 $root=[IO.Path]::GetDirectoryName($public)
 $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
 if([IO.Path]::GetFileName($public) -cne 'UI' -or
    [IO.Path]::GetDirectoryName($root) -ine $temp -or
    [IO.Path]::GetFileName($root) -cnotmatch '^BGM-R17-SPLIT-LAYOUT-FIXTURE-[0-9a-f]{32}$'){throw 'Only a marked review fixture may admit activity.'}
 $marker=Join-Path $root 'fixture.txt'
 Assert-R17AdmissionPlain $marker $root
 if((Get-Item -LiteralPath $marker).Length -gt 128 -or [IO.File]::ReadAllText($marker) -cne 'BGM-R17-SPLIT-LAYOUT-FIXTURE-V1'){throw 'Unknown admission fixture.'}
 $gate=Join-Path $public 'MaintenanceGate';$activity=Join-Path $gate 'activity.lock';$request=Join-Path $gate 'maintenance-request.json'
 foreach($p in @($public,$gate,$activity)){Assert-R17AdmissionPlain $p $root}
 $file=Get-Item -LiteralPath $activity -Force -ErrorAction Stop
 if($file.PSIsContainer -or $file.Length -ne 0){throw 'Invalid activity lease file.'}
 if(Test-Path -LiteralPath $request -ErrorAction Stop){throw 'Maintenance pending; no new activity.'}
 $lease=$null
 try{
  $lease=[IO.FileStream]::new($activity,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
  # The second check closes the race with publication. If the marker appears
  # after this check, the installer must wait for this shared lease to close.
  if(Test-Path -LiteralPath $request -ErrorAction Stop){throw 'Maintenance pending; no new activity.'}
  $result=$lease;$lease=$null;return $result
 }finally{if($null -ne $lease){$lease.Dispose()}}
}
