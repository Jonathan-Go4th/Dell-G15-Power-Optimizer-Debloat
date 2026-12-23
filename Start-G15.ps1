#requires -Version 5.1
#requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
function Run-Step($Number, $Path, [string[]]$Arguments = @()) {
    Write-Host "`n[$Number] $Path" -ForegroundColor Cyan
    & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $Path) @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Step $Number failed (exit $LASTEXITCODE)." }
}
function Quick {
    Run-Step '05' 'Power\G15-Power-Optimization.ps1' @('-Apply')
    Run-Step '06' 'Power\Battery-Mode-Optimization.ps1'
    Run-Step '07' 'Final\G15-PostDebloat-Final.ps1'
}
Write-Host 'DELL G15 OPTIMIZATION TOOLKIT'
Write-Host '1. Audit dump (read only)'
Write-Host '2. Full optimization'
Write-Host '3. Quick optimization'
Write-Host '0. Exit'
switch (Read-Host 'Select mode') {
    '1' {
        Run-Step 'Audit' 'Debloat\Debloat-audit.ps1'
        Run-Step 'Check' 'Final\G15-PostDebloat-Check.ps1'
    }
    '2' {
        Write-Warning 'Full mode is aggressive: review configurations before applying. It can remove apps, disable BitLocker, search, printing and other features. Back up important data first.'
        if ((Read-Host 'Apply all seven stages? [y/N]') -ne 'Y') { return }
        Run-Step '01' 'O&O\Run-OO.ps1'
        Run-Step '02' 'CTT\Run-CTT.ps1'
        Run-Step '03' 'Raphire\Run-Raphire.ps1'
        Run-Step '04' 'Debloat\G15-Precision-Debloat.ps1' @('-Apply')
        Quick
        if ((Read-Host 'Restart now? [y/N]') -eq 'Y') { Restart-Computer }
    }
    '3' { Quick }
    '0' { return }
    default { Write-Host 'Invalid selection.' }
}
