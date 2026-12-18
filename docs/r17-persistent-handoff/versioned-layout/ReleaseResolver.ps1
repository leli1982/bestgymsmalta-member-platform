#Requires -Version 5.1
# Read/verify only. Same resolver may be used by worker and ordinary-user UI.
# Public UI resolution touches only the UI subtree, never the machine credential store.
Set-StrictMode -Version Latest
$script:R17PrivatePaths=@('Transport.ps1','Startup.ps1','Preview.ps1','Provisioning.ps1','Vault.ps1','PersistentHandoffWorker.ps1','Pipe.cs','ActivityAdmission.ps1')
$script:R17PublicPaths=@('Client.ps1','Pipe.cs','Hu20-KioskDisplay.ps1','ActivityAdmission.ps1')
function Assert-R17VersionedRuntime {throw 'Versioned R17 runtime remains release-locked.'}
function Test-R17LayoutDigest($Value){return ($Value -is [string] -and $Value -cmatch '^[0-9a-f]{64}$')}
function Get-R17LayoutDigest([string]$Path){return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()}
function Test-R17LayoutFields($Value,[string[]]$Names){
 if($null -eq $Value -or $Value -isnot [pscustomobject]){return $false}
 $keys=@($Value.PSObject.Properties.Name)
 if($keys.Count -ne $Names.Count){return $false}
 foreach($n in $Names){if($keys -cnotcontains $n){return $false}}
 return $true
}
function Assert-R17LayoutPlain([string]$Path,[string]$Boundary){
 $b=[IO.Path]::GetFullPath($Boundary).TrimEnd('\')
 $p=[IO.Path]::GetFullPath($Path)
 if($p -ine $b -and -not $p.StartsWith($b+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Path outside release boundary.'}
 while($true){
  $item=Get-Item -LiteralPath $p -Force -ErrorAction Stop
  if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Release reparse point rejected.'}
  if($p -ieq $b){break}
  $p=[IO.Path]::GetDirectoryName($p);if(-not $p){throw 'Release boundary not reached.'}
 }
}
function Read-R17LayoutJson([string]$Path,[string]$Boundary,[int]$MaxBytes){
 Assert-R17LayoutPlain $Path $Boundary
 $f=Get-Item -LiteralPath $Path -Force
 if($f.PSIsContainer -or $f.Length -lt 2 -or $f.Length -gt $MaxBytes){throw 'Release metadata size rejected.'}
 return ([Text.UTF8Encoding]::new($false,$true).GetString([IO.File]::ReadAllBytes($Path))|ConvertFrom-Json -ErrorAction Stop)
}
function Read-R17LayoutManifest([string]$Path,[string]$Boundary,[string]$Digest){
 if(-not(Test-R17LayoutDigest $Digest)){throw 'Invalid release manifest identifier.'}
 Assert-R17LayoutPlain $Path $Boundary
 if((Get-R17LayoutDigest $Path) -cne $Digest){throw 'Manifest integrity rejected.'}
 $m=Read-R17LayoutJson $Path $Boundary 8192
 if(-not(Test-R17LayoutFields $m @('schema','mode','version','files')) -or $m.schema -cne 'r17-split-release-v1' -or
    $m.mode -cne 'synthetic-only' -or $m.version -isnot [string] -or $m.version -cnotmatch '^\d{1,4}\.\d{1,4}\.\d{1,4}$' -or
    $m.files -isnot [array] -or $m.files.Count -ne ($script:R17PrivatePaths.Count+$script:R17PublicPaths.Count)){throw 'Manifest contract rejected.'}
 $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 foreach($row in $m.files){
  if(-not(Test-R17LayoutFields $row @('side','path','sha256')) -or $row.side -isnot [string] -or $row.path -isnot [string] -or -not(Test-R17LayoutDigest $row.sha256)){throw 'Invalid manifest entry.'}
  if(($row.side -ceq 'private' -and $script:R17PrivatePaths -ccontains $row.path) -or ($row.side -ceq 'public' -and $script:R17PublicPaths -ccontains $row.path)){
   if(-not $seen.Add($row.side+'/'+$row.path)){throw 'Duplicate manifest entry.'}
  }else{throw 'Unexpected manifest path.'}
 }
 return $m
}
function Read-R17LayoutSelection([string]$PublicRoot){
 $s=Read-R17LayoutJson (Join-Path $PublicRoot 'active-release.json') $PublicRoot 1024
 if(-not(Test-R17LayoutFields $s @('schema','active','previous')) -or $s.schema -cne 'r17-split-selector-v1' -or
    -not(Test-R17LayoutDigest $s.active) -or ($null -ne $s.previous -and (-not(Test-R17LayoutDigest $s.previous) -or $s.previous -ceq $s.active))){throw 'Invalid split selector.'}
 return $s
}
function Assert-R17LayoutSide([string]$Boundary,[string]$Digest,[ValidateSet('private','public')][string]$Side){
 if(-not(Test-R17LayoutDigest $Digest)){throw 'Invalid release digest.'}
 $dir=Join-Path (Join-Path $Boundary 'Releases') ('r17-'+$Digest)
 Assert-R17LayoutPlain $dir $Boundary
 $m=Read-R17LayoutManifest (Join-Path $dir 'release-manifest.json') $Boundary $Digest
 $rows=@($m.files|Where-Object {$_.side -ceq $Side})
 $actual=@(Get-ChildItem -LiteralPath $dir -Force)
 if($actual.Count -ne ($rows.Count+1)){throw 'Release file count rejected.'}
 $expected=@($rows.path)+@('release-manifest.json')
 foreach($item in $actual){if($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $expected -cnotcontains $item.Name){throw 'Unexpected release file.'}}
 foreach($row in $rows){$p=Join-Path $dir $row.path;Assert-R17LayoutPlain $p $Boundary;if((Get-R17LayoutDigest $p) -cne $row.sha256){throw 'Release payload integrity rejected.'}}
 return [pscustomobject]@{directory=$dir;version=$m.version;digest=$Digest;manifest=$m}
}
function Resolve-R17VersionedUI([string]$PublicRoot){
 # No private-root argument by design. The ordinary user cannot read private code or vault.
 $s=Read-R17LayoutSelection $PublicRoot
 return (Assert-R17LayoutSide $PublicRoot $s.active public)
}
function Resolve-R17VersionedWorker([string]$IdentityRoot){
 $public=Join-Path $IdentityRoot 'UI';$s=Read-R17LayoutSelection $public
 $p=Assert-R17LayoutSide $IdentityRoot $s.active private
 $u=Assert-R17LayoutSide $public $s.active public
 if($p.digest -cne $u.digest){throw 'Worker and UI release mismatch.'}
 return $p
}
