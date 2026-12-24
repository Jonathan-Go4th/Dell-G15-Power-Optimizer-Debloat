#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param([switch]$Recovery)

$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot

$stages = @(
    @{Id=1; Name='O&O ShutUp10++'; Path='O&O\Run-OO.ps1'; Options=@('OneDrive','Outlook','LockScreen')}
    @{Id=2; Name='CTT WinUtil'; Path='CTT\Run-CTT.ps1'; Options=@('OneDrive','BitLocker','Outlook','LockScreen')}
    @{Id=3; Name='Raphire Win11Debloat'; Path='Raphire\Run-Raphire.ps1'; Options=@()}
    @{Id=4; Name='Precision Debloat'; Path='Debloat\G15-Precision-Debloat.ps1'; Options=@('Outlook','LockScreen'); Arguments=@('-Apply')}
    @{Id=5; Name='Power Optimization'; Path='Power\G15-Power-Optimization.ps1'; Options=@(); Arguments=@('-Apply')}
    @{Id=6; Name='Battery Optimization'; Path='Power\Battery-Mode-Optimization.ps1'; Options=@()}
    @{Id=7; Name='Final Optimization'; Path='Final\G15-PostDebloat-Final.ps1'; Options=@()}
)
$features = @('OneDrive','BitLocker','Outlook','LockScreen')

function Run-Step($Number, $Path, [string[]]$Arguments = @()) {
    Write-Host "`n[$Number] $Path" -ForegroundColor Cyan
    & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $Path) @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Step $Number failed (exit $LASTEXITCODE)." }
}

function Confirm-Choice([string]$Prompt) {
    return ((Read-Host "$Prompt [y/N]").Trim() -eq 'Y')
}

function Read-Numbers([string]$Prompt, [int[]]$Allowed, [switch]$AllowEmpty) {
    while ($true) {
        $answer = (Read-Host $Prompt).Trim()
        if ($answer -eq '0') { return 0 }
        if (!$answer -and $AllowEmpty) { return }
        if ($answer -match '^[1-7](\s*,\s*[1-7])*$') {
            $ids = @($answer.Split(',') | ForEach-Object { [int]$_.Trim() } | Sort-Object -Unique)
            if (@($ids | Where-Object { $_ -notin $Allowed }).Count -eq 0) { return $ids }
        }
        Write-Warning 'Invalid selection. Enter the displayed numbers separated by commas, or 0 to cancel.'
    }
}

function Resolve-Stages([int[]]$Ids) {
    if (5 -in $Ids) { $Ids += 6 }
    return @($Ids | Sort-Object -Unique)
}

function Run-Recovery {
    Write-Host 'RESTORE SAVED TOOLKIT STATE'
    Write-Host '1. Restore the prior power plan and recorded power settings'
    Write-Host '2. Restore the latest journaled Precision Debloat changes'
    Write-Host '0. Exit'
    Write-Warning 'Use backups for this PC and account. Final and third-party changes require separate recovery.'
    switch (Read-Host 'Select recovery action') {
        '1' { if (Confirm-Choice 'Restore power settings for the active toolkit plan?') {
            Run-Step 'Restore power' 'Power\G15-Power-Optimization.ps1' @('-RestoreLatest')
        } }
        '2' { if (Confirm-Choice 'Restore the latest unrestored Precision Debloat journal?') {
            Run-Step 'Restore debloat' 'Debloat\G15-Precision-Debloat.ps1' @('-RestoreLatest')
        } }
        '0' { return }
        default { Write-Warning 'Invalid selection.' }
    }
}

if ($Recovery) { Run-Recovery; return }

Write-Host 'DELL G15 OPTIMIZATION TOOLKIT'
Write-Host '1. Audit dump (read only)'
Write-Host '2. Full optimization'
Write-Host '3. Quick optimization'
Write-Host '4. Custom optimization'
Write-Host '0. Exit'
$mode = Read-Host 'Select mode'
switch ($mode) {
    '1' {
        Run-Step 'Audit' 'Debloat\Debloat-audit.ps1'
        Run-Step 'Check' 'Final\G15-PostDebloat-Check.ps1'
        return
    }
    '2' { $ids = @(1..7) }
    '3' { $ids = @(5..7) }
    '4' {
        Write-Host "`nCUSTOM - select stages (05 always includes 06)"
        $stages | ForEach-Object { Write-Host ('{0}. {1}' -f $_.Id, $_.Name) }
        Write-Host '0. Cancel'
        $ids = @(Read-Numbers 'Stages (e.g. 2,5,7)' (1..7))
        if (0 -in $ids) { return }
    }
    '0' { return }
    default { Write-Warning 'Invalid selection.'; return }
}

$queue = @(Resolve-Stages $ids)
if (5 -in $ids -and 6 -notin $ids) {
    Write-Host 'Added stage 06: Battery Optimization is required by Power Optimization.' -ForegroundColor Cyan
}
$activeStages = @($stages | Where-Object { $_.Id -in $queue })
$available = @($activeStages | ForEach-Object { $_.Options } | Sort-Object -Unique)
$keep = @()
if ($available.Count -gt 0) {
    Write-Host "`nPRESERVE FEATURES (Enter = original NUCLEAR defaults)"
    $allowed = @(for ($i=0; $i -lt $features.Count; $i++) {
        if ($features[$i] -in $available) {
            Write-Host ('{0}. Keep {1}' -f ($i+1), $features[$i])
            $i+1
        }
    })
    Write-Host '0. Cancel'
    $chosen = @(Read-Numbers 'Features to keep (comma-separated)' $allowed -AllowEmpty)
    if (0 -in $chosen) { return }
    $keep = @(foreach ($i in $chosen) { $features[$i-1] })
    Write-Host 'Keep means skip the applicable tweaks, not restore previously disabled features.'
}

Write-Host "`nEXECUTION PLAN" -ForegroundColor Cyan
foreach ($stage in $activeStages) {
    $label = if ($stage.Id -eq 6 -and 5 -in $queue) { ' (required by stage 05)' } else { '' }
    Write-Host ('{0:00}. {1}{2}' -f $stage.Id, $stage.Name, $label)
}
foreach ($feature in $features) {
    $status = if ($feature -notin $available) { 'Not targeted by selected stages' }
        elseif ($feature -in $keep) { 'Preserve' } else { 'Original preset' }
    Write-Host ("{0}: {1}" -f $feature, $status)
}
if (@($queue | Where-Object { $_ -le 4 }).Count) {
    Write-Warning 'Debloat stages can disable Windows features, search, printing, notifications or driver updates. Third-party changes may not be reversible.'
    Write-Warning 'Review the selected presets and verify an independent backup before continuing.'
}
if (2 -in $queue) {
    Write-Warning 'CTT may remove apps and data and make installed Windows updates impossible to uninstall.'
    if ('BitLocker' -notin $keep) {
        Write-Warning 'The NUCLEAR BitLocker action can decrypt the Windows drive, removing data-at-rest protection. Save your recovery key and verify that this is permitted on your PC.'
        if ((Read-Host 'Type DECRYPT to authorize the BitLocker disabling action, or Enter to cancel').Trim() -cne 'DECRYPT') { return }
    }
    if ('OneDrive' -notin $keep) { Write-Warning 'OneDrive removal is selected. Verify synced files and independent backups.' }
}
if (5 -in $queue) { Write-Warning 'The active power plan changes; Intel AX201 Wi-Fi may briefly disconnect.' }
if (6 -in $queue) { Write-Host 'AC and DC power modes will be set to Best power efficiency.' }
if (7 -in $queue) { Write-Warning 'Final changes visual effects, Windows AI service and Storage Sense.' }

if (!(Confirm-Choice 'Apply the displayed execution plan?')) { return }
foreach ($stage in $activeStages) {
    $stepArgs = @()
    if ($stage.ContainsKey('Arguments')) { $stepArgs += $stage.Arguments }
    foreach ($feature in $keep) {
        if ($feature -in $stage.Options) { $stepArgs += "-Keep$feature" }
    }
    Run-Step ('{0:00}' -f $stage.Id) $stage.Path $stepArgs
}
Write-Host 'Selected stages completed.' -ForegroundColor Green
if ($mode -eq '2' -or ($mode -eq '4' -and @($queue | Where-Object { $_ -le 4 }).Count)) {
    if (Confirm-Choice 'Restart now?') { Restart-Computer }
}
