#Requires -Version 5.1
# Separate R17 credential store; cannot read or reuse V11.1 credential file or entropy.
Set-StrictMode -Version Latest
function Read-R17ServiceIdentity([string]$IdentityRoot,[string]$ExpectedTerminalId){
    Assert-R17SyntheticWorker
    if([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne 'S-1-5-19' -or [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0){throw 'Protected Local Service required.'}
    $expectedRoot=(Get-R17NativeStartupContract).root
    if($IdentityRoot -cne $expectedRoot){throw 'Unexpected R17 identity root.'}
    $p=Join-Path $IdentityRoot 'r17-service-credentials.dpapi'
    $f=Get-Item -LiteralPath $p -Force
    if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.Length -lt 1 -or $f.Length -gt 16384){throw 'Invalid R17 vault.'}
    Add-Type -AssemblyName System.Security
    $cipher=[IO.File]::ReadAllBytes($p);$raw=$null
    try{
        $raw=[Security.Cryptography.ProtectedData]::Unprotect($cipher,[Text.Encoding]::UTF8.GetBytes('BGM-HU20-R17-TEST-PORTABLE-V1'),[Security.Cryptography.DataProtectionScope]::LocalMachine)
        $v=[Text.UTF8Encoding]::new($false,$true).GetString($raw)|ConvertFrom-Json
        $machine=([string](Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid)).ToLowerInvariant()
        if($machine -cnotmatch '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' -or $v.machineGuid -cne $machine -or $v.terminalId -cne $ExpectedTerminalId){throw 'R17 vault binding mismatch.'}
        Assert-R17Identity $v
        $null=New-R17PreviewCookies $v.preview
        return $v
    }finally{if($null -ne $raw){[Array]::Clear($raw,0,$raw.Length)};[Array]::Clear($cipher,0,$cipher.Length)}
}
