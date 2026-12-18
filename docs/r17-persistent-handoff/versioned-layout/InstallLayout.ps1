#Requires -Version 5.1
# Integrate actual pinned R17 source into a split immutable code layout.
# Review-only: all file mutations are constrained to a disposable Windows fixture.
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'ReleaseResolver.ps1')
$script:R17LayoutSource=$PSScriptRoot
$script:R17LayoutSourcePins=@(
 @{side='private';path='Transport.ps1';source='../windows/Transport.ps1';sha256='e55a9bc0518430c5537b9604ea6c41f6c26593443490cda10be11c07cd3f8241'},
 @{side='private';path='Startup.ps1';source='../windows/Startup.ps1';sha256='db65a007ef8c417cc7021757c8aefc426dc8b7f4d22cd42061babd8560215d62'},
 @{side='private';path='Preview.ps1';source='../windows/Preview.ps1';sha256='518df1f17ff3cea1018d6c62d1d569e277afe1a1b63dd2014bb8c0b7f83601d5'},
 @{side='private';path='Provisioning.ps1';source='../windows/Provisioning.ps1';sha256='dae8614e12dee76d24964d3c42fc6940d994bfdb550018ecba7344f8f150d3a0'},
 @{side='private';path='Vault.ps1';source='payload/Vault.ps1';sha256='9d616612a8563f3814145d9638ff85a08435a6579379313ae59be92a14c6c097'},
 @{side='private';path='PersistentHandoffWorker.ps1';source='payload/PersistentHandoffWorker.ps1';sha256='6655a6cbe57ee74ce806359c4a9a7394e3b144f5e3b3fe6aaea4eb205625a556'},
 @{side='private';path='Pipe.cs';source='../windows/Pipe.cs';sha256='5b2b86d794358ded52e4d8c4d7facc436720a80b684b099ff77cc811ae748197'},
 @{side='private';path='ActivityAdmission.ps1';source='payload/ActivityAdmission.ps1';sha256='d553d6f14afcbd0bd943c7bdaee857875fe1080bf3692fd74375531be2a31590'},
 @{side='public';path='Client.ps1';source='payload/Client.ps1';sha256='1e5d89f72edcedc78515c57d6cc59889150c297f93bb0e912ade58da0eeb2b37'},
 @{side='public';path='ActivityAdmission.ps1';source='payload/ActivityAdmission.ps1';sha256='d553d6f14afcbd0bd943c7bdaee857875fe1080bf3692fd74375531be2a31590'},
 @{side='public';path='Pipe.cs';source='../windows/UI/Pipe.cs';sha256='5b2b86d794358ded52e4d8c4d7facc436720a80b684b099ff77cc811ae748197'},
 @{side='public';path='Hu20-KioskDisplay.ps1';source='../windows/UI/Hu20-KioskDisplay.ps1';sha256='f41ee71b33297d6aa09df0845f0cdf878a2eee259447044e9f552b72217701d7'}
)
function Assert-R17SplitFixture([string]$Root){
 $r=[IO.Path]::GetFullPath($Root)
 $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
 if([IO.Path]::GetDirectoryName($r) -ine $temp -or [IO.Path]::GetFileName($r) -cnotmatch '^BGM-R17-SPLIT-LAYOUT-FIXTURE-[0-9a-f]{32}$'){throw 'Only isolated split-layout fixture roots may be modified.'}
 Assert-R17LayoutPlain $r $temp
 $marker=Join-Path $r 'fixture.txt';Assert-R17LayoutPlain $marker $r
 if([IO.File]::ReadAllText($marker) -cne 'BGM-R17-SPLIT-LAYOUT-FIXTURE-V1'){throw 'Fixture marker mismatch.'}
 Assert-R17LayoutPlain (Join-Path $r 'UI') $r
}
function Enter-R17SplitLock([string]$Root){
 Assert-R17SplitFixture $Root;$path=Join-Path $Root 'layout.lock'
 if(Test-Path -LiteralPath $path){Assert-R17LayoutPlain $path $Root}
 return [IO.FileStream]::new($path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}
function Initialize-R17SplitDispatchers([string]$Root){
 $lock=Enter-R17SplitLock $Root
 try{
  $public=Join-Path $Root 'UI'
  $entries=@(
   @{source='ReleaseResolver.ps1';dest=(Join-Path $Root 'ReleaseResolver.ps1')},
   @{source='ReleaseResolver.ps1';dest=(Join-Path $public 'ReleaseResolver.ps1')},
   @{source='WorkerDispatch.ps1';dest=(Join-Path $Root 'PersistentHandoffWorker.ps1')},
   @{source='ClientDispatch.ps1';dest=(Join-Path $public 'Client.ps1')}
  )
  foreach($e in $entries){if(Test-Path -LiteralPath $e.dest){throw 'Existing dispatcher; no overwrite.'}}
  foreach($e in $entries){$src=Join-Path $script:R17LayoutSource $e.source;[IO.File]::Copy($src,$e.dest,$false);if((Get-R17LayoutDigest $src) -cne (Get-R17LayoutDigest $e.dest)){throw 'Dispatcher copy failed.'}}
  $null=[IO.Directory]::CreateDirectory((Join-Path $Root 'Releases'))
  $null=[IO.Directory]::CreateDirectory((Join-Path $public 'Releases'))
 }finally{$lock.Dispose()}
}
function Add-R17SplitSourceRelease([string]$Root,[string]$Version){
 if($Version -cnotmatch '^\d{1,4}\.\d{1,4}\.\d{1,4}$'){throw 'Invalid fixture release version.'}
 $lock=Enter-R17SplitLock $Root;$stages=@()
 try{
  $public=Join-Path $Root 'UI'
  $rows=@(foreach($row in $script:R17LayoutSourcePins){
   $source=[IO.Path]::GetFullPath((Join-Path $script:R17LayoutSource $row.source))
   if((Get-R17LayoutDigest $source) -cne $row.sha256){throw ('Pinned R17 source mismatch: '+$row.side+'/'+$row.path)}
   if($source.EndsWith('.ps1')){$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errors);if($errors.Count){throw 'Candidate PowerShell parse failed.'}}
   [ordered]@{side=$row.side;path=$row.path;sha256=$row.sha256}
  })
  $bytes=[Text.UTF8Encoding]::new($false).GetBytes(([ordered]@{schema='r17-split-release-v1';mode='synthetic-only';version=$Version;files=$rows}|ConvertTo-Json -Depth 4 -Compress))
  $sha=[Security.Cryptography.SHA256]::Create();try{$digest=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
  foreach($side in @('private','public')){
   $boundary=if($side -ceq 'private'){$Root}else{$public}
   $store=Join-Path $boundary 'Releases';Assert-R17LayoutPlain $store $boundary
   $final=Join-Path $store ('r17-'+$digest)
   if(Test-Path -LiteralPath $final){$null=Assert-R17LayoutSide $boundary $digest $side;continue}
   $stage=Join-Path $store ('.stage-'+[Guid]::NewGuid().ToString('N'));$stages+=@($stage)
   $null=[IO.Directory]::CreateDirectory($stage)
   foreach($row in $script:R17LayoutSourcePins|Where-Object {$_.side -ceq $side}){
    $source=[IO.Path]::GetFullPath((Join-Path $script:R17LayoutSource $row.source));$dest=Join-Path $stage $row.path
    [IO.File]::Copy($source,$dest,$false);if((Get-R17LayoutDigest $dest) -cne $row.sha256){throw 'Staged copy digest mismatch.'}
   }
   [IO.File]::WriteAllBytes((Join-Path $stage 'release-manifest.json'),$bytes)
   if((Get-R17LayoutDigest (Join-Path $stage 'release-manifest.json')) -cne $digest){throw 'Staged manifest digest mismatch.'}
   [IO.Directory]::Move($stage,$final)
   $null=Assert-R17LayoutSide $boundary $digest $side
  }
  return $digest
 }finally{try{foreach($stage in $stages){if(Test-Path -LiteralPath $stage){Assert-R17LayoutPlain $stage $Root;Remove-Item -LiteralPath $stage -Recurse -Force}}}finally{$lock.Dispose()}}
}
function Set-R17SplitFixtureSelection([string]$Root,[string]$Digest,[AllowNull()][object]$ExpectedActive){
 $lock=Enter-R17SplitLock $Root
 try{
  $public=Join-Path $Root 'UI';$path=Join-Path $public 'active-release.json'
  $active=$null;if(Test-Path -LiteralPath $path){$active=(Read-R17LayoutSelection $public).active}
  if($active -cne $ExpectedActive){throw 'Selection changed. No retry before inventory.'}
  $null=Assert-R17LayoutSide $Root $Digest private;$null=Assert-R17LayoutSide $public $Digest public
  if($active -ceq $Digest){return}
  $tmp=Join-Path $public ('selector-'+[Guid]::NewGuid().ToString('N')+'.tmp')
  $data=[Text.UTF8Encoding]::new($false).GetBytes(([ordered]@{schema='r17-split-selector-v1';active=$Digest;previous=$active}|ConvertTo-Json -Compress))
  $created=$false
  try{
   $f=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough);$created=$true
   try{$f.Write($data,0,$data.Length);$f.Flush($true)}finally{$f.Dispose()}
   if(Test-Path -LiteralPath $path){[IO.File]::Replace($tmp,$path,[NullString]::Value)}else{[IO.File]::Move($tmp,$path)}
   $created=$false
  }finally{if($created -and (Test-Path -LiteralPath $tmp)){Remove-Item -LiteralPath $tmp -Force}}
  if((Resolve-R17VersionedWorker $Root).digest -cne $Digest -or (Resolve-R17VersionedUI $public).digest -cne $Digest){throw 'Split activation not confirmed.'}
 }finally{$lock.Dispose()}
}
