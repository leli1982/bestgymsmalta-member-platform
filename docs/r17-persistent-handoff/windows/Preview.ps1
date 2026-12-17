#Requires -Version 5.1
# Immutable preview authorization exchange. No secret output or production access.
# Only the synthetic stopped-terminal setup may exchange a scoped Share link.
Set-StrictMode -Version Latest
function Get-R17ShareExchangeUri([string]$Link) {
    $origin=[Uri]::new($script:R17Origin)
    [Uri]$u=$null
    if([string]::IsNullOrWhiteSpace($Link) -or $Link.Length -gt 8192 -or -not [Uri]::TryCreate($Link.Trim(),[UriKind]::Absolute,[ref]$u)){throw 'Invalid R17 Share link.'}
    if($u.Scheme -cne 'https' -or $u.Host -cne $origin.Host -or $u.Port -ne 443 -or $u.UserInfo -or $u.Fragment){throw 'R17 Share link must be for the exact TEST deployment.'}
    $m=[regex]::Match($u.Query,'^\?_vercel_share=([^&#]+)$')
    if(-not $m.Success){throw 'Missing R17 Share token.'}
    $token=[Uri]::UnescapeDataString($m.Groups[1].Value)
    if($token -cnotmatch '^[A-Za-z0-9._-]{12,256}$'){throw 'Invalid R17 Share token format.'}
    return [Uri]::new($script:R17Endpoint+'?_vercel_share='+[Uri]::EscapeDataString($token))
}
function Assert-R17PreviewRedirect([Uri]$Uri) {
    $origin=[Uri]::new($script:R17Origin)
    if(-not $Uri.IsAbsoluteUri -or $Uri.Scheme -cne 'https' -or $Uri.Host -cne $origin.Host -or $Uri.Port -ne 443 -or $Uri.UserInfo -or $Uri.Fragment -or $Uri.AbsolutePath -cne ([Uri]$script:R17Endpoint).AbsolutePath){throw 'Unexpected R17 preview redirect.'}
}
function New-R17PreviewRecord([string]$Link) {
    Assert-R17SyntheticInstaller
    $jar=New-Object Net.CookieContainer;$next=$null;$req=$null;$res=$null;$stage='format'
    try {
        $next=Get-R17ShareExchangeUri $Link
        $Link=$null
        [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
        $confirmed=$false
        for($i=0;$i -lt 4;$i++){
            $stage='redirect';Assert-R17PreviewRedirect $next
            $stage='exchange';$req=[Net.HttpWebRequest]::Create($next);$req.AllowAutoRedirect=$false;$req.Proxy=$null;$req.Method='GET';$req.CookieContainer=$jar;$req.Timeout=15000;$req.ReadWriteTimeout=15000;$req.KeepAlive=$false;$req.Accept='application/json'
            try {
                $res=$req.GetResponse();$status=[int]$res.StatusCode
                if($status -eq 200){
                    if($res.ResponseUri.AbsolutePath -cne ([Uri]$script:R17Endpoint).AbsolutePath -or $res.ContentType -notmatch '^application/json(?:\s*;|$)'){throw 'Unexpected R17 health response.'}
                    $stage='health';$stream=$res.GetResponseStream();$mem=[IO.MemoryStream]::new();$buf=New-Object byte[] 1024
                    try{while(($n=$stream.Read($buf,0,$buf.Length)) -gt 0){if($mem.Length+$n -gt 4096){throw 'Health response too large.'};$mem.Write($buf,0,$n)};$health=[Text.UTF8Encoding]::new($false,$true).GetString($mem.ToArray())|ConvertFrom-Json}finally{$stream.Dispose();$mem.Dispose()}
                    if($health.ok -isnot [bool] -or -not $health.ok -or $health.mode -cne 'synthetic-test' -or $health.version -cne 'R17' -or $health.physicalCapture -isnot [bool] -or $health.physicalCapture -or $health.productionRelease -isnot [bool] -or $health.productionRelease){throw 'R17 health not confirmed.'}
                    $confirmed=$true;break
                }
                if($status -notin @(301,302,303,307,308) -or -not $res.Headers['Location']){throw 'Preview exchange not confirmed.'}
                $next=[Uri]::new($next,$res.Headers['Location'])
            }finally{if($null -ne $res){$res.Dispose();$res=$null};if($null -ne $req){$req.Abort();$req=$null}}
        }
        if(-not $confirmed){throw 'Preview redirect limit exceeded.'}
        $stage='cookies';$expires=[DateTimeOffset]::UtcNow.AddHours(4);$accepted=@()
        foreach($c in $jar.GetCookies([Uri]$script:R17Endpoint)){
            if($c.Name -cnotin @('_vercel_jwt','_vercel_share') -or $c.Expired){continue}
            if($c.Value -cnotmatch '^[A-Za-z0-9._~%+=/-]{16,4096}$'){throw 'Unexpected preview cookie format.'}
            if($c.Expires -ne [DateTime]::MinValue){$e=[DateTimeOffset]::new($c.Expires.ToUniversalTime());if($e -lt $expires){$expires=$e}}
            $accepted+=@{name=$c.Name;value=$c.Value}
        }
        if($expires -le [DateTimeOffset]::UtcNow.AddMinutes(2)){throw 'Preview authorization expires too soon.'}
        $record=[pscustomobject]@{origin=$script:R17Origin;expiresAt=$expires.ToString('o');cookies=$accepted}
        $null=New-R17PreviewCookies $record
        return $record
    }catch{
        if($_.Exception -is [Net.WebException] -and $null -ne $_.Exception.Response){$_.Exception.Response.Dispose()}
        # Never pass the original exception, request URI, Share token or cookie to output.
        throw ('R17 preview exchange not confirmed at '+$stage+'. No credential stored.')
    }finally{$Link=$null;$next=$null;$jar=$null}
}
