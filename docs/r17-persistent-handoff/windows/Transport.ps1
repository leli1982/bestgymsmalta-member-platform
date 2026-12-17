#Requires -Version 5.1
# Isolated synthetic handoff only. No recognition/attendance transport.
Set-StrictMode -Version Latest
$script:R17Origin='https://bestgymsmalta-member-platform-elw8a9w8y-leliapap-2558s-projects.vercel.app'
$script:R17Endpoint=$script:R17Origin+'/api/staff-hu20/r17-test'
$script:HandoffEndpoint=$script:R17Origin+'/api/staff-hu20/r17-persistent-handoff'
$script:R17Guid='^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
function New-R17PreviewCookies($Preview) {
    if ($null -eq $Preview -or $Preview.origin -cne $script:R17Origin) { throw 'R17 preview origin not confirmed.' }
    $expiry=[DateTimeOffset]::Parse([string]$Preview.expiresAt,[Globalization.CultureInfo]::InvariantCulture)
    if ($expiry -le [DateTimeOffset]::UtcNow -or $expiry -gt [DateTimeOffset]::UtcNow.AddHours(4).AddMinutes(1)) { throw 'R17 preview authorization expired.' }
    $items=@($Preview.cookies); if ($items.Count -lt 1 -or $items.Count -gt 2) { throw 'Invalid preview cookie count.' }
    $jar=New-Object Net.CookieContainer; $names=@(); $total=0
    foreach ($item in $items) {
        if ([string]$item.name -cnotin @('_vercel_jwt','_vercel_share') -or [string]$item.value -cnotmatch '^[A-Za-z0-9._~%+=/-]{16,4096}$' -or $names -ccontains [string]$item.name) { throw 'Invalid R17 preview cookie.' }
        $total+=([string]$item.value).Length; if ($total -gt 6000) { throw 'Preview cookies too large.' }
        $names+=[string]$item.name
        $cookie=[Net.Cookie]::new([string]$item.name,[string]$item.value,'/'); $cookie.Secure=$true; $cookie.Expires=$expiry.UtcDateTime
        $jar.Add([Uri]$script:R17Origin,$cookie)
    }
    return $jar
}
function Assert-R17Identity($Identity) {
    if ($Identity.origin -cne $script:R17Origin -or $Identity.protocol -cne 'R17' -or $Identity.gymId -cne 'bgm-talqroqq' -or [string]$Identity.terminalId -cnotmatch $script:R17Guid -or [string]$Identity.terminalSecret -cnotmatch '^[0-9a-f]{64}$') { throw 'Separate R17 terminal identity required.' }
}
function Assert-R17SyntheticInstaller {
 $id=[Security.Principal.WindowsIdentity]::GetCurrent();$p=[Security.Principal.WindowsPrincipal]::new($id)
 if(-not [Environment]::Is64BitProcess -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0 -or -not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Elevated interactive synthetic installer required.'}
}
function Assert-R17SyntheticWorker {
 if(-not [Environment]::Is64BitProcess -or [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0 -or [Security.Principal.WindowsIdentity]::GetCurrent().User.Value -cne 'S-1-5-19'){throw 'Protected Local Service required.'}
}
function Invoke-R17HandoffRequest($Identity,[ValidateSet('health','verify','handoff')][string]$Operation,[string]$Ticket='') {
 if($Operation -ceq 'handoff'){Assert-R17SyntheticWorker;if($Ticket -cnotmatch '^[0-9a-f]{64}$'){throw 'Invalid handoff ticket.'}}else{if([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ceq 'S-1-5-19'){Assert-R17SyntheticWorker}else{Assert-R17SyntheticInstaller}}
 Assert-R17Identity $Identity
 $endpoint=$script:R17Endpoint;if($Operation -ceq 'handoff'){$endpoint=$script:HandoffEndpoint}
 $req=$null;$res=$null;$bytes=$null
 try{
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  $req=[Net.HttpWebRequest]::Create($endpoint);$req.AllowAutoRedirect=$false;$req.Proxy=$null;$req.Timeout=15000;$req.ReadWriteTimeout=15000;$req.KeepAlive=$false;$req.Accept='application/json';$req.CookieContainer=New-R17PreviewCookies $Identity.preview
  if($Operation -ceq 'health'){$req.Method='GET'}else{
   $req.Method='POST';$req.ContentType='application/json';$req.Headers['Authorization']='Bearer '+[string]$Identity.terminalSecret;$req.Headers['x-bgm-hu20-terminal-id']=[string]$Identity.terminalId
   $body=@{operation='verify'};if($Operation -ceq 'handoff'){$body=@{operation='consume';ticket=$Ticket}}
   $bytes=[Text.Encoding]::UTF8.GetBytes(($body|ConvertTo-Json -Compress));$req.ContentLength=$bytes.Length;$stream=$req.GetRequestStream();try{$stream.Write($bytes,0,$bytes.Length)}finally{$stream.Dispose()}
  }
  $res=$req.GetResponse();if([int]$res.StatusCode -ne 200 -or $res.ResponseUri.AbsoluteUri -cne $endpoint -or $res.ContentType -notmatch '^application/json(?:\s*;|$)'){throw 'Unexpected TEST response.'}
  $stream=$res.GetResponseStream();$mem=[IO.MemoryStream]::new();$buf=New-Object byte[] 1024
  try{while(($n=$stream.Read($buf,0,$buf.Length)) -gt 0){if($mem.Length+$n -gt 4096){throw 'Response too large.'};$mem.Write($buf,0,$n)};$r=[Text.UTF8Encoding]::new($false,$true).GetString($mem.ToArray())|ConvertFrom-Json}finally{$stream.Dispose();$mem.Dispose()}
  if($r.ok -isnot [bool] -or -not $r.ok){throw 'TEST response not confirmed.'}
  if($Operation -ceq 'handoff'){
   if($r.mode -cne 'persistent-handoff-test' -or $r.consumed -isnot [bool] -or -not $r.consumed -or $r.syntheticOnly -isnot [bool] -or -not $r.syntheticOnly -or $r.terminalId -cne $Identity.terminalId -or [string]$r.scopeId -cnotmatch $script:R17Guid -or [string]$r.receiptId -cnotmatch $script:R17Guid){throw 'Handoff not confirmed.'}
   foreach($f in @('physicalCapture','productionRelease','attendancePersisted')){if($r.$f -isnot [bool] -or $r.$f){throw 'Unsafe TEST response.'}}
  }elseif($r.mode -cne 'synthetic-test'){throw 'Unexpected preflight mode.'}
  return $r
 }catch{if($_.Exception -is [Net.WebException] -and $null -ne $_.Exception.Response){$_.Exception.Response.Dispose()};throw 'Synthetic TEST request not confirmed. No automatic retry.'}
 finally{if($null -ne $bytes){[Array]::Clear($bytes,0,$bytes.Length)};if($null -ne $res){$res.Dispose()};if($null -ne $req){$req.Abort()};$Ticket=$null;$Identity=$null}
}
