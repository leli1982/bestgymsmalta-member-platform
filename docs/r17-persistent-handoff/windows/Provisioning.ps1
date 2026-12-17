#Requires -Version 5.1
# Dedicated stopped-terminal synthetic provisioning only.
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'Preview.ps1')
function New-R17ProvisioningRecord($Registration,$Preview,[string]$MachineGuid) {
    # Exact R17 register response; no legacy credential conversion or fallback.
    if ($null -eq $Registration -or $Registration.ok -isnot [bool] -or -not $Registration.ok -or
        $Registration.mode -cne 'synthetic-test' -or $Registration.gymId -cne 'bgm-talqroqq' -or
        $Registration.enabled -isnot [bool] -or $Registration.enabled -or
        [string]$Registration.terminalId -cnotmatch $script:R17Guid -or
        [string]$Registration.terminalSecret -cnotmatch '^[0-9a-f]{64}$' -or
        $MachineGuid -cnotmatch '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') { throw 'Stopped R17 registration required.' }
    $record=[pscustomobject]@{
        origin=$script:R17Origin; protocol='R17'; gymId='bgm-talqroqq';
        terminalId=[string]$Registration.terminalId; terminalSecret=[string]$Registration.terminalSecret;
        machineGuid=$MachineGuid; preview=$Preview
    }
    Assert-R17Identity $record
    $null=New-R17PreviewCookies $Preview
    return $record
}
function Assert-R17ProvisioningRoot([string]$Root) {
    $expected=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'BGM-HU20-R17-ISOLATED-TEST'
    if ($Root -cne $expected -or -not [Environment]::Is64BitProcess) { throw 'Invalid R17 install root.' }
    $principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator required.' }
    $directory=Get-Item -LiteralPath $Root -Force
    if (-not $directory.PSIsContainer -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid R17 install directory.' }
    $acl=Get-Acl -LiteralPath $Root
    if (-not $acl.AreAccessRulesProtected -or $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -cne 'S-1-5-32-544') { throw 'Unprotected R17 directory.' }
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    $seen=@()
    foreach($rule in $rules){
        $sid=$rule.IdentityReference.Value
        if($rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow -or $sid -cnotin @('S-1-5-32-544','S-1-5-18','S-1-5-19') -or $rule.IsInherited -or $seen -ccontains $sid){throw 'Unexpected R17 root permissions.'}
        $rights=[int64]$rule.FileSystemRights
        if($sid -ceq 'S-1-5-19'){
            $allowed=[int64]([Security.AccessControl.FileSystemRights]::ReadAndExecute -bor [Security.AccessControl.FileSystemRights]::Synchronize)
            if(($rights -band (-bnot $allowed)) -ne 0 -or ($rights -band [int64][Security.AccessControl.FileSystemRights]::ReadAndExecute) -ne [int64][Security.AccessControl.FileSystemRights]::ReadAndExecute){throw 'Invalid R17 service access.'}
        }elseif($rights -ne [int64][Security.AccessControl.FileSystemRights]::FullControl){throw 'Invalid administrative access.'}
        $inherit=[Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        if($rule.InheritanceFlags -ne $inherit -or $rule.PropagationFlags -ne [Security.AccessControl.PropagationFlags]::None){throw 'Invalid R17 ACL inheritance.'}
        $seen+=$sid
    }
    if($seen.Count -ne 3){throw 'Incomplete R17 root ACL.'}
}
function Write-R17NewFile([string]$Path,[byte[]]$Bytes) {
    $f=[IO.FileStream]::new($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::WriteThrough)
    try{$f.Write($Bytes,0,$Bytes.Length);$f.Flush($true)}catch{$f.Dispose();Remove-Item -LiteralPath $Path -Force -ErrorAction Stop;throw}finally{$f.Dispose()}
}

function Confirm-R17StoppedProvisioning($Identity){
    Assert-R17SyntheticInstaller
    $h=Invoke-R17HandoffRequest $Identity health
    if($h.version -cne 'R17' -or $h.physicalCapture -isnot [bool] -or $h.physicalCapture -or $h.productionRelease -isnot [bool] -or $h.productionRelease){throw 'Unsafe provisioning health response.'}
    $v=Invoke-R17HandoffRequest $Identity verify
    if($v.terminalId -cne $Identity.terminalId -or $v.gymId -cne $Identity.gymId -or $v.verified -isnot [bool] -or -not $v.verified -or $v.attendanceEnabled -isnot [bool] -or $v.attendanceEnabled){throw 'Stopped terminal verification not confirmed.'}
}

function Install-R17ProvisioningRecord([string]$Root,$Registration,$Preview) {
    Assert-R17SyntheticInstaller
    Assert-R17ProvisioningRoot $Root
    $machine=([string](Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid)).ToLowerInvariant()
    $record=New-R17ProvisioningRecord $Registration $Preview $machine
    $terminalId=[string]$record.terminalId
    # No provisioned service/task/URI is started here. The stopped-terminal preflight is separate from launch.
    $vault=Join-Path $Root 'r17-service-credentials.dpapi'
    $config=Join-Path $Root 'r17-service-config.json'
    if((Test-Path -LiteralPath $vault) -or (Test-Path -LiteralPath $config)){throw 'Existing R17 identity; refusing overwrite.'}
    Confirm-R17StoppedProvisioning $record
    Add-Type -AssemblyName System.Security
    $raw=$null;$cipher=$null;$configBytes=$null;$vaultCreated=$false;$configCreated=$false
    try{
        $raw=[Text.UTF8Encoding]::new($false,$true).GetBytes(($record|ConvertTo-Json -Depth 6 -Compress))
        if($raw.Length -gt 12000){throw 'R17 identity too large.'}
        $cipher=[Security.Cryptography.ProtectedData]::Protect($raw,[Text.Encoding]::UTF8.GetBytes('BGM-HU20-R17-TEST-PORTABLE-V1'),[Security.Cryptography.DataProtectionScope]::LocalMachine)
        $configBytes=[Text.UTF8Encoding]::new($false).GetBytes((@{origin=$record.origin;protocol=$record.protocol;gymId=$record.gymId;terminalId=$record.terminalId;machineGuid=$machine}|ConvertTo-Json -Compress))
        # The root is fresh and protected; never overwrite another service identity.
        # Track partial files before writing; no service start or task changes in this module.
        Write-R17NewFile $vault $cipher;$vaultCreated=$true
        Write-R17NewFile $config $configBytes;$configCreated=$true
        if((Get-Item -LiteralPath $vault).Length -ne $cipher.Length -or (Get-Item -LiteralPath $config).Length -ne $configBytes.Length){throw 'R17 provisioning write not confirmed.'}
    }catch{
        if($configCreated -and (Test-Path -LiteralPath $config)){Remove-Item -LiteralPath $config -Force -ErrorAction Stop}
        if($vaultCreated -and (Test-Path -LiteralPath $vault)){Remove-Item -LiteralPath $vault -Force -ErrorAction Stop}
        throw 'R17 provisioning failed. No service activation attempted.'
    }finally{
        if($null -ne $raw){[Array]::Clear($raw,0,$raw.Length)}
        if($null -ne $cipher){[Array]::Clear($cipher,0,$cipher.Length)}
        if($null -ne $configBytes){[Array]::Clear($configBytes,0,$configBytes.Length)}
        $record=$null;$Registration=$null;$Preview=$null
    }
    return [pscustomobject]@{provisioned=$true;terminalId=$terminalId;physicalCapture=$false;productionRelease=$false}
}
