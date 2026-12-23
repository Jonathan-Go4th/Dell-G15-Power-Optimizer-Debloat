#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param([switch]$Recovery)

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

if ($Recovery) {
    Write-Host 'RESTORE SAVED TOOLKIT STATE'
    Write-Host '1. Restore the prior power plan and recorded power settings'
    Write-Host '2. Restore the latest journaled Precision Debloat changes'
    Write-Host '0. Exit'
    Write-Warning 'Restore uses backups for this PC and account. Review the matching run first. Final tweaks and third-party changes require separate recovery.'
    switch (Read-Host 'Select recovery action') {
        '1' {
            if ((Read-Host 'Restore power settings from the backup for the active toolkit plan? [y/N]') -eq 'Y') {
                Run-Step 'Restore power' 'Power\G15-Power-Optimization.ps1' @('-RestoreLatest')
            }
        }
        '2' {
            if ((Read-Host 'Restore the latest unrestored Precision Debloat journal? [y/N]') -eq 'Y') {
                Run-Step 'Restore debloat' 'Debloat\G15-Precision-Debloat.ps1' @('-RestoreLatest')
            }
        }
        '0' { return }
        default { Write-Host 'Invalid selection.' }
    }
    return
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
        Write-Warning 'Full mode can decrypt the Windows drive, remove apps and user data, and make installed Windows updates impossible to uninstall. It also changes search, printing and driver update behavior.'
        Write-Warning 'Review the presets and recovery instructions. Verify an independent backup and save the BitLocker recovery key before proceeding. The third-party stages have limited recovery.'
        if ((Read-Host 'Apply all seven stages? [y/N]') -ne 'Y') { return }
        Run-Step '01' 'O&O\Run-OO.ps1'
        Run-Step '02' 'CTT\Run-CTT.ps1'
        Run-Step '03' 'Raphire\Run-Raphire.ps1'
        Run-Step '04' 'Debloat\G15-Precision-Debloat.ps1' @('-Apply')
        Quick
        if ((Read-Host 'Restart now? [y/N]') -eq 'Y') { Restart-Computer }
    }
    '3' {
        Write-Warning 'Quick mode changes the active power plan, AC/DC power modes, visual effects, Windows AI service and Storage Sense. Intel AX201 Wi-Fi may briefly disconnect.'
        if ((Read-Host 'Apply Power, Battery and Final stages? [y/N]') -eq 'Y') { Quick }
    }
    '0' { return }
    default { Write-Host 'Invalid selection.' }
}
