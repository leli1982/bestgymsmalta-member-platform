#Requires -Version 5.1
$ErrorActionPreference='Stop';Set-StrictMode -Version Latest
$root=$PSScriptRoot;$setup=Join-Path $root 'Setup.ps1';$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseFile($setup,[ref]$tokens,[ref]$errors);if($errors.Count){$errors|ForEach-Object{Write-Host $_.Message};throw 'Setup PowerShell parse failed'}
# Guard source-level allowed vendor operations, not a physical SDK proof.
$code=Get-Content -LiteralPath (Join-Path $root 'ReaderReadiness.cs') -Raw
foreach($blocked in @('GetImage','CreateTemplate','MatchTemplate','GetTemplate','HttpWebRequest','HttpClient','Supabase')){if($code.Contains($blocked)){throw 'Unsupported capture or network operation in readiness diagnostic'}}
$out=Join-Path $root 'build';$null=[IO.Directory]::CreateDirectory($out);$exe=Join-Path $out 'BGM-R17-Reader-Readiness-TEST.exe'
$csc=Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /target:exe /platform:x64 /optimize+ "/out:$exe" "/resource:$setup,BGM.ReaderReadiness.Setup" (Join-Path $root 'ReaderReadiness.cs') (Join-Path $root 'ReadinessSupervisor.cs')
if($LASTEXITCODE -ne 0){throw 'Compilation failed'}
& $exe --selftest
if($LASTEXITCODE -ne 0){throw 'Readiness classification tests failed'}
Get-FileHash -LiteralPath $exe -Algorithm SHA256|Format-List
Write-Host 'PASS: no-capture readiness diagnostic compiled. No physical SDK calls executed in CI.'
