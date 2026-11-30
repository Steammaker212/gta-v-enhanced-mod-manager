#Requires -Version 5.1
<#
  GTAV-Enhanced-Launcher.ps1 - the old entry point.

  No arguments: starts GTAV-Enhanced-Gui.ps1 in its own hidden PowerShell and
  exits. The terminal you launched this from is left alone (nothing is hidden or
  closed); the GUI is a separate process with its own window.

  Arguments (-Status, -Install ..., -Density ...): runs the console manager in
  this window, exactly as before. Shortcuts that pass arguments keep working.
#>
$ErrorActionPreference = 'Stop'

$manager = Join-Path $PSScriptRoot 'GTAV-Enhanced-ModManager.ps1'
$gui     = Join-Path $PSScriptRoot 'GTAV-Enhanced-Gui.ps1'

if ($args.Count -eq 0) {
    if (-not (Test-Path -LiteralPath $gui)) {
        Write-Host 'GTAV-Enhanced-Gui.ps1 is missing next to this file.' -ForegroundColor Red
        Read-Host 'Enter to close'
        exit 1
    }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', ('"{0}"' -f $gui))
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -WindowStyle Hidden
    exit 0
}

if (-not (Test-Path -LiteralPath $manager)) {
    Write-Host 'GTAV-Enhanced-ModManager.ps1 is missing next to this file.' -ForegroundColor Red
    Read-Host 'Enter to close'
    exit 1
}
try { $Host.UI.RawUI.WindowTitle = 'GTA V Enhanced Mod Manager' } catch { }
& $manager @args
$code = $LASTEXITCODE
if ($null -eq $code) { $code = 0 }
exit $code
