#Requires -Version 5.1
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$backup = Join-Path $env:ProgramData ('G15-PostDebloat\' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
New-Item -ItemType Directory -Path $backup -Force | Out-Null
reg.exe export 'HKCU\Control Panel\Desktop' "$backup\Desktop.reg" /y
if ($LASTEXITCODE -ne 0) { throw 'Desktop backup failed.' }
$svc = Get-Service WSAIFabricSvc -ErrorAction SilentlyContinue
if ($svc) {
    reg.exe export 'HKLM\SYSTEM\CurrentControlSet\Services\WSAIFabricSvc' "$backup\WSAIFabricSvc.reg" /y
    if ($LASTEXITCODE -ne 0) { throw 'Service backup failed.' }
    $svc.Status.ToString() | Set-Content "$backup\AI-ServiceStatus.txt"
}
$task = Get-ScheduledTask -TaskPath '\Microsoft\Windows\DiskFootprint\' -TaskName 'StorageSense' -ErrorAction SilentlyContinue
if ($task) {
    Export-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName | Set-Content "$backup\StorageSense.xml" -Encoding Unicode
    $task.Settings.Enabled | Set-Content "$backup\StorageSense-Enabled.txt"
}
if (-not ('G15FinalVisual' -as [type])) {
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class G15FinalVisual {
 [DllImport("user32.dll", SetLastError=true)]
 public static extern bool SystemParametersInfo(uint action, uint param, IntPtr value, uint flags);
 [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)]
 public static extern bool GetPreference(uint action, uint param, out int value, uint flags);
}
"@
}
$failures = @()
foreach ($effect in @(
    @{Name='Window shadows'; Set=0x1025; Get=0x1024},
    @{Name='Menu fading'; Set=0x1013; Get=0x1012},
    @{Name='Tooltip fading'; Set=0x1019; Get=0x1018},
    @{Name='Screen saver'; Set=0x0011; Get=0x0010}
)) {
    $value = 0
    $ok = [G15FinalVisual]::SystemParametersInfo($effect.Set, 0, [IntPtr]::Zero, 3)
    $verified = [G15FinalVisual]::GetPreference($effect.Get, 0, [ref]$value, 0)
    if ($ok -and $verified -and $value -eq 0) { Write-Host "[OK] $($effect.Name) disabled" -ForegroundColor Green }
    else { $failures += $effect.Name; Write-Warning "$($effect.Name): could not verify" }
}
# Font smoothing deliberately untouched.
if ($svc) {
    try {
        Set-Service WSAIFabricSvc -StartupType Disabled
        if ((Get-Service WSAIFabricSvc).Status -ne 'Stopped') { Stop-Service WSAIFabricSvc }
        if ((Get-Service WSAIFabricSvc).Status -ne 'Stopped' -or (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\WSAIFabricSvc').Start -ne 4) { throw 'Verification failed' }
        Write-Host '[OK] AI service disabled' -ForegroundColor Green
    } catch { $failures += 'AI service'; Write-Warning $_.Exception.Message }
}
if ($task) {
    try {
        Disable-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName | Out-Null
        if ((Get-ScheduledTask -TaskPath $task.TaskPath -TaskName $task.TaskName).Settings.Enabled) { throw 'Verification failed' }
        Write-Host '[OK] Storage Sense task disabled' -ForegroundColor Green
    } catch { $failures += 'Storage Sense'; Write-Warning $_.Exception.Message }
}
Write-Host "Backup: $backup"
Write-Host 'Font smoothing, power plan, GPU settings and WSL untouched.'
if ($failures.Count) { throw ('Unverified changes: ' + ($failures -join ', ')) }
Write-Host 'Completed. Restart when convenient.' -ForegroundColor Cyan
