#Requires -Version 5.1
# Disposable worker. Never loads or executes candidate application code.
param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
if([IO.Path]::GetFileName($Root) -cnotmatch '^BGM-R17-RELEASE-STORE-FIXTURE-[0-9a-f]{32}$' -or
   [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-19' -or
   [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0){exit 91}
try{
 if([IO.File]::ReadAllText((Join-Path $Root 'fixture.txt')) -cne 'BGM-R17-RELEASE-STORE-FIXTURE-V1'){exit 92}
 $r=Get-Content -LiteralPath (Join-Path $Root 'start-request.json') -Raw|ConvertFrom-Json
 $s=Get-Content -LiteralPath (Join-Path $Root 'active-release.json') -Raw|ConvertFrom-Json
 if($r.challenge -cnotmatch '^[0-9a-f]{32}$' -or $r.release -cnotmatch '^[0-9a-f]{64}$' -or $r.release -cne $s.active){exit 93}
 $dir=Join-Path (Join-Path $Root 'Releases') ('r17-'+$r.release)
 $manifest=Join-Path $dir 'release-manifest.json'
 if((Get-FileHash -LiteralPath $manifest -Algorithm SHA256).Hash.ToLowerInvariant() -cne $r.release){exit 94}
 $m=Get-Content -LiteralPath $manifest -Raw|ConvertFrom-Json
 # Failure is explicitly injected by harmless fixture version, not by executing its files.
 if($m.version -ceq '9.9.9'){exit 95}
 $p=[Diagnostics.Process]::GetCurrentProcess()
 try{
  $ready=@{schema='fixture-readiness-v1';challenge=$r.challenge;release=$r.release;pid=$p.Id;startTicks=$p.StartTime.ToUniversalTime().Ticks.ToString();identity='S-1-5-19';session=0;physicalCapture=$false;attendance=$false}
  $state=Join-Path $Root 'State';$tmp=Join-Path $state ('ready-'+$r.challenge+'.tmp');$dest=Join-Path $state 'fixture-ready.json'
  [IO.File]::WriteAllText($tmp,($ready|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
  if([IO.File]::Exists($dest)){[IO.File]::Replace($tmp,$dest,[NullString]::Value)}else{[IO.File]::Move($tmp,$dest)}
 }finally{$p.Dispose()}
 while($true){Start-Sleep -Seconds 1}
}catch{exit 96}
