#Requires -Version 5.1
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
# Regression: Windows PowerShell 5.1 must pass a true null backup path.
$regression=Join-Path ([IO.Path]::GetTempPath()) ('BGM-R17-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($regression)
try {
 $startup=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Startup.ps1') -Raw
 if(-not $startup.Contains('[IO.File]::Replace($tmp,$path,[NullString]::Value)')){throw 'Ready marker replacement regression.'}
 $tmp=Join-Path $regression 'new.txt';$path=Join-Path $regression 'ready.txt'
 [IO.File]::WriteAllText($tmp,'new');[IO.File]::WriteAllText($path,'old')
 [IO.File]::Replace($tmp,$path,[NullString]::Value)
 if([IO.File]::ReadAllText($path) -cne 'new' -or (Test-Path -LiteralPath $tmp)){throw 'Ready marker replacement failed.'}
 Write-Host 'PASS: existing ready marker atomic replacement (restart regression).'
}finally{Remove-Item -LiteralPath $regression -Recurse -Force}
$names=@('Setup.ps1','Transport.ps1','Startup.ps1','Preview.ps1','Provisioning.ps1','Vault.ps1','PersistentHandoffWorker.ps1','Pipe.cs','UI/Client.ps1','UI/Pipe.cs','UI/Hu20-KioskDisplay.ps1')
$root=$PSScriptRoot;$out=Join-Path $root 'build';$null=[IO.Directory]::CreateDirectory($out)
Add-Type -AssemblyName System.IO.Compression;Add-Type -AssemblyName System.IO.Compression.FileSystem
$zpath=Join-Path $out 'payload.zip';if(Test-Path -LiteralPath $zpath){throw 'Fresh build required.'}
$z=[IO.Compression.ZipFile]::Open($zpath,[IO.Compression.ZipArchiveMode]::Create);$pins=@()
try{foreach($n in $names){$p=Join-Path $root ($n.Replace('/','\'));if($p.EndsWith('.ps1')){$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($p,[ref]$tokens,[ref]$errors);if($errors.Count){$errors|ForEach-Object{Write-Host ($n+': '+$_.Message)};throw 'PowerShell parse failed.'}};$h=(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant();$pins+=(' {"'+$n+'","'+$h+'"},');$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z,$p,$n,[IO.Compression.CompressionLevel]::Optimal)}}finally{$z.Dispose()}
Add-Type -Path (Join-Path $root 'Pipe.cs');Write-Host 'PASS: PowerShell 5.1 parser and exact R17 pipe compile.'
# Compile the actual display C# body without opening a window.
$display=Get-Content -LiteralPath (Join-Path $root 'UI\Hu20-KioskDisplay.ps1') -Raw;$m=[regex]::Match($display,"(?s)-TypeDefinition @'\r?\n(.*?)\r?\n'@");if(-not $m.Success){throw 'Display code not found.'};Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition $m.Groups[1].Value
$cs=(Get-Content -LiteralPath (Join-Path $root 'Installer.cs') -Raw).Replace('/* PAYLOAD_HASHES */',($pins -join [Environment]::NewLine));$source=Join-Path $out 'Installer.cs';[IO.File]::WriteAllText($source,$cs,[Text.UTF8Encoding]::new($false))
$compiler=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe';$compression=Join-Path (Split-Path -Parent $compiler) 'System.IO.Compression.dll';$exe=Join-Path $out 'BGM-R17-Persistent-SYNTHETIC-TEST.exe'
& $compiler /nologo /target:exe /platform:x64 /optimize+ "/reference:$compression" "/out:$exe" "/resource:$zpath,BGM.Synthetic.Payload" $source
if($LASTEXITCODE -ne 0){throw 'EXE compilation failed.'};& $exe --verify;if($LASTEXITCODE -ne 0){throw 'EXE verification failed.'}
Get-FileHash -LiteralPath $exe -Algorithm SHA256|Format-List;Write-Host 'Built unsigned internal SYNTHETIC TEST only. Actual persistent install not performed.'
