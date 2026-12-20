# Builds IT.Helper.exe (logo icon, asks for Administrator rights, ITHelper.ps1 embedded inside it).
# Run it after every change to ITHelper.ps1. Needs the .NET SDK (https://dotnet.microsoft.com/download):
#   powershell -ExecutionPolicy Bypass -File .\Build-Exe.ps1
$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot

# Stop on syntax errors in the script before building
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $dir 'ITHelper.ps1'), [ref]$null, [ref]$errs)
if ($errs) { $errs | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }; throw 'Syntax errors, IT.Helper.exe was not built.' }

$out = Join-Path ([IO.Path]::GetTempPath()) 'ITHelper-build'
dotnet build (Join-Path $dir 'launcher\ITHelper.Launcher.csproj') -c Release -o $out --nologo
if ($LASTEXITCODE -ne 0) { throw 'dotnet build failed, IT.Helper.exe was not built.' }

$exe = Join-Path $dir 'IT.Helper.exe'
Copy-Item (Join-Path $out 'IT.Helper.exe') $exe -Force
"Built $exe ({0:N0} bytes)" -f (Get-Item $exe).Length
