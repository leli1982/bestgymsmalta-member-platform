#Requires -Version 5.1
# Read-only standalone EXE publisher evidence; no launch/sign/install.
Set-StrictMode -Version Latest
function Test-R17TrustDigest($s){return ($s -is [string] -and $s -cmatch '^[0-9a-f]{64}$')}
function Get-R17TrustDigest([byte[]]$Bytes){
 $sha=[Security.Cryptography.SHA256]::Create()
 try{return [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}
function Assert-R17LocalExePath([string]$Path) {
 if($Path -notmatch '^[A-Za-z]:[\\/]+' -or $Path.Substring(2).Contains(':')){throw 'Only a local absolute Windows executable path accepted.'}
 $full=[IO.Path]::GetFullPath($Path)
 if([IO.Path]::GetExtension($full) -ine '.exe'){throw 'Standalone EXE required.'}
 $p=$full;$first=$true
 while($true){
  $item=Get-Item -LiteralPath $p -Force -ErrorAction Stop
  if(($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'Executable or ancestor is a reparse point.'}
  if($first -and $item.PSIsContainer){throw 'Not a regular executable file.'}
  $first=$false
  $next=[IO.Path]::GetDirectoryName($p);if(-not $next){break};$p=$next
 }
 return $full
}
function Test-R17ExplicitCodeSigningEku($Cert) {
 if($null -eq $Cert){return $false}
 try{
  $ekus=@($Cert.Extensions|Where-Object {$_.Oid.Value -ceq '2.5.29.37'})
  if($ekus.Count -ne 1){return $false}
  $typed=[Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($ekus[0],$ekus[0].Critical)
  return @($typed.EnhancedKeyUsages|Where-Object {$_.Value -ceq '1.3.6.1.5.5.7.3.3'}).Count -eq 1
 }catch{return $false}
}
function Get-R17PackagePublisherObservation([string]$Path) {
 $full=Assert-R17LocalExePath $Path
 $f=$null;$sha=$null
 try{
  # Deny writers/deleters while hashing and asking Windows for signature status.
  $f=[IO.FileStream]::new($full,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
  if($f.Length -lt 64 -or $f.Length -gt 2147483648){throw 'Executable size outside review limits.'}
  if($f.ReadByte() -ne 77 -or $f.ReadByte() -ne 90){throw 'Missing EXE header.'}
  $f.Position=0;$sha=[Security.Cryptography.SHA256]::Create()
  $first=[BitConverter]::ToString($sha.ComputeHash($f)).Replace('-','').ToLowerInvariant()
  # A selected catalog signature is deliberately not standalone evidence.
  $s=Microsoft.PowerShell.Security\Get-AuthenticodeSignature -LiteralPath $full -ErrorAction Stop
  $f.Position=0;$second=[BitConverter]::ToString($sha.ComputeHash($f)).Replace('-','').ToLowerInvariant()
  if($second -cne $first){throw 'Executable bytes changed during review.'}
  $null=Assert-R17LocalExePath $full
  $pin=$null;if($null -ne $s.SignerCertificate){$pin=Get-R17TrustDigest ($s.SignerCertificate.RawData)}
  return [pscustomobject]@{
   fileSha256=$first;windowsStatus=[string]$s.Status;signatureType=[string]$s.SignatureType
   signerCertificateSha256=$pin;explicitCodeSigningEku=(Test-R17ExplicitCodeSigningEku $s.SignerCertificate)
   timestampCertificatePresent=($null -ne $s.TimeStamperCertificate);releaseAuthorized=$false
  }
 }finally{if($null -ne $sha){$sha.Dispose()};if($null -ne $f){$f.Dispose()}}
}
function Test-R17PublisherEvidencePolicy($Observation,[string]$ExpectedPackageSha256,[string[]]$ApprovedPublisherCertificateSha256) {
 # Only for protected, locally generated evidence and independently authorized pins.
 # A match is NOT release authorization, live revocation proof or a signed manifest.
 try{
  if(-not(Test-R17TrustDigest $ExpectedPackageSha256) -or $null -eq $ApprovedPublisherCertificateSha256 -or $ApprovedPublisherCertificateSha256.Count -lt 1){return $false}
  foreach($pin in $ApprovedPublisherCertificateSha256){if(-not(Test-R17TrustDigest $pin)){return $false}}
  if($null -eq $Observation){return $false}
  return (
   (Test-R17TrustDigest $Observation.fileSha256) -and $Observation.fileSha256 -ceq $ExpectedPackageSha256 -and
   $Observation.windowsStatus -ceq 'Valid' -and $Observation.signatureType -ceq 'Authenticode' -and
   (Test-R17TrustDigest $Observation.signerCertificateSha256) -and $ApprovedPublisherCertificateSha256 -ccontains $Observation.signerCertificateSha256 -and
   $Observation.explicitCodeSigningEku -is [bool] -and $Observation.explicitCodeSigningEku -and
   $Observation.timestampCertificatePresent -is [bool] -and $Observation.timestampCertificatePresent
  )
 }catch{return $false}
}
function Get-R17InstallerPublisherReleaseStatus {
 # No independent BGM publisher pin, exact final package hash or signed release manifest approved.
 return [pscustomobject]@{publisherTrustConfirmed=$false;releaseAuthorized=$false;status='AWAITING_APPROVED_PUBLISHER_AND_FINAL_PACKAGE'}
}
