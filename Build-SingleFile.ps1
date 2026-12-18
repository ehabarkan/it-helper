# Builds ITHelper.bat (one file: batch launcher + the GUI) from ITHelper.ps1.
# Run it after every change to ITHelper.ps1:
#   powershell -ExecutionPolicy Bypass -File .\Build-SingleFile.ps1
$dir = $PSScriptRoot
$ps1 = [IO.File]::ReadAllText((Join-Path $dir 'ITHelper.ps1'), [Text.Encoding]::UTF8).TrimStart([char]0xFEFF)

$header = @'
<# :
@echo off
:: =====================================================================
::  IT Helper by Techvers v5.0 - single file edition
::  This file is a batch launcher with the PowerShell GUI inside it.
::  Double-click it. It asks for Administrator rights.
:: =====================================================================
set "ITH_SELF=%~f0"
set "ITH_RUN=. ([scriptblock]::Create([IO.File]::ReadAllText($env:ITH_SELF, [Text.Encoding]::UTF8)))"
if /i "%~1"=="/selftest" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -Command "%ITH_RUN% -SelfTest"
    exit /b
)
net session >nul 2>&1 || (
    powershell.exe -NoProfile -Command "Start-Process -FilePath $env:ITH_SELF -Verb RunAs"
    exit /b
)
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -Command "%ITH_RUN%"
exit /b
#>

'@

$single = ($header + $ps1) -replace "`r?`n", "`r`n"
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($single, [ref]$null, [ref]$errs)
if ($errs) { $errs | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }; throw 'Syntax errors, ITHelper.bat was not written.' }

# No BOM: cmd.exe cannot read the first line of a batch file that starts with a BOM
$out = Join-Path $dir 'ITHelper.bat'
[IO.File]::WriteAllText($out, $single, (New-Object Text.UTF8Encoding($false)))
"Built $out ({0:N0} bytes)" -f (Get-Item $out).Length
