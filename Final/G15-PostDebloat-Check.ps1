#requires -Version 5.1
<#
Dell G15 5530 - NUCLEAR post-debloat targeted READ-ONLY checker (v1.0).
No registry writes, service/task changes, powercfg changes, app launches,
WSL launches, GPU polling, network calls, or saved reports.
Run in your own interactive Windows user account, preferably elevated.
Add-Type compiles a temporary in-process native query helper (GET calls only).
Targets are proposals from the post-CTT/Raphire review, not automatic changes.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Continue'
$rows = New-Object 'System.Collections.Generic.List[object]'
$section = ''
function Add-Check {
    param([string]$Name,[string]$Current,[string]$Target,[string]$Status,[string]$Note='')
    [void]$rows.Add([pscustomobject]@{Section=$section; Check=$Name; Current=$Current; Target=$Target; Status=$Status; Note=$Note})
}
function Show-Value($Value) {
    if ($null -eq $Value) { return '(null)' }
    if ($Value -is [byte[]]) { return (($Value | ForEach-Object { '{0:X2}' -f $_ }) -join ' ') }
    if ($Value -is [array]) { return ($Value -join '; ') }
    return [string]$Value
}
function Read-Reg([string]$Path,[string]$Name) {
    try {
        $k = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($k.GetValueNames() -notcontains $Name) {
            return [pscustomobject]@{State='MISSING';Value=$null}
        }
        return [pscustomobject]@{State='FOUND';Value=$k.GetValue($Name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)}
    } catch [System.Management.Automation.ItemNotFoundException] {
        return [pscustomobject]@{State='MISSING';Value=$null}
    } catch {
        return [pscustomobject]@{State='UNKNOWN';Value=$null}
    }
}
function Check-Reg {
    param([string]$Name,[string]$Path,[string]$ValueName,$Expected=$null,[string]$Target='',[string]$Note='',[switch]$DefaultOK)
    $r=Read-Reg $Path $ValueName
    if ($r.State -eq 'FOUND') {
        $s='REVIEW'
        if ($null -ne $Expected) {
            if (@($Expected | ForEach-Object { [string]$_ }) -contains (Show-Value $r.Value)) { $s='MATCH' } else { $s='DIFF' }
        }
        Add-Check $Name (Show-Value $r.Value) $Target $s $Note
    } elseif ($r.State -eq 'MISSING') {
        $s='UNKNOWN'
        if ($DefaultOK) { $s='DEFAULT' }
        Add-Check $Name '(not set)' $Target $s $Note
    } else { Add-Check $Name '(unreadable)' $Target 'UNKNOWN' $Note }
}
function Manual([string]$Name,[string]$Target,[string]$Note) {
    Add-Check $Name '(not safely detectable)' $Target 'MANUAL' $Note
}
function Check-Service([string]$Name,[string]$Target,[string]$Expected='') {
    $r=Read-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\$Name" 'Start'
    try {
        $svc=Get-Service -Name $Name -ErrorAction Stop
        $start=[string]$svc.StartType
        if ($r.State -eq 'FOUND') { $start += (' (Start={0})' -f $r.Value) }
        $s='REVIEW'
        if ($Expected) { if ([string]$svc.StartType -eq $Expected) {$s='MATCH'} else {$s='DIFF'} }
        if ($Expected -eq 'Disabled' -and $svc.Status -ne 'Stopped') { $s='DIFF' }
        Add-Check $Name ("$($svc.Status); $start") $Target $s 'Manual or Ready does not mean active CPU.'
    } catch {
        $state='UNKNOWN'; $current='service not returned'
        if ($r.State -eq 'MISSING') { $state='ABSENT'; $current='not installed (no service key)' }
        Add-Check $Name $current $Target $state 'No service is created.'
    }
}
function Check-Task([string]$Path,[string]$Name,[string]$Target,[string]$Expected='') {
    try {
        $ts=@(Get-ScheduledTask -TaskPath $Path -TaskName $Name -ErrorAction Stop)
        if (!$ts.Count) { Add-Check "$Path$Name" '(not returned)' $Target 'UNKNOWN'; return }
        foreach ($t in $ts) {
            $enabled=[bool]$t.Settings.Enabled
            $s='REVIEW'
            if ($Expected -eq 'Disabled') { if (!$enabled) {$s='MATCH'} else {$s='DIFF'} }
            if ($Expected -eq 'Enabled') { if ($enabled) {$s='MATCH'} else {$s='DIFF'} }
            $last='last run unavailable'
            try {
                $i=Get-ScheduledTaskInfo -InputObject $t -ErrorAction Stop
                $last='LastRun={0}; result={1}' -f $i.LastRunTime,$i.LastTaskResult
            } catch {}
            Add-Check ($t.TaskPath+$t.TaskName) ("$($t.State); enabled=$enabled") $Target $s $last
        }
    } catch {
        Add-Check "$Path$Name" '(not found or inaccessible)' $Target 'UNKNOWN' 'No task changes made.'
    }
}
function Check-Process([string]$Label,[string[]]$Names,[string]$Target) {
    $p=@(Get-Process -Name $Names -ErrorAction SilentlyContinue)
    $s='REVIEW'; if (!$p.Count) {$s='NOT RUNNING'}
    Add-Check $Label ("$($p.Count) process(es)") $Target $s 'Snapshot only; does not establish ongoing CPU use.'
}

Write-Host 'Dell G15 - NUCLEAR post-debloat checker | READ ONLY' -ForegroundColor Cyan
Write-Host ('User: {0} | PowerShell: {1} | {2}' -f $env:USERNAME,$PSVersionTable.PSVersion,(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Write-Host 'MATCH = observed target; DIFF = different; DEFAULT = relevant override absent; REVIEW/UNKNOWN/MANUAL = do not blindly change.'
Write-Host 'Collecting focused checks (no full system audit)...' -ForegroundColor Cyan

# Native GET-only SystemParametersInfo + battery saver flag.
$native=$false
try {
    if (-not ('G15ReadOnly.Native' -as [type])) {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace G15ReadOnly {
    public static class Native {
        [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SPI(uint action, uint param, out int value, uint flags);
        [StructLayout(LayoutKind.Sequential)]
        private struct ANIMATIONINFO { public uint cbSize; public int iMinAnimate; }
        [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SPIAnim(uint action, uint param, ref ANIMATIONINFO value, uint flags);
        [StructLayout(LayoutKind.Sequential)]
        private struct POWERSTATUS {
            public byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag;
            public uint BatteryLifeTime, BatteryFullLifeTime;
        }
        [DllImport("kernel32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetSystemPowerStatus(out POWERSTATUS status);
        public static int GetFlag(uint action) {
            int v;
            // Only known GET actions; never accept an arbitrary setter.
            switch(action) {
                case 0x1042: case 0x1002: case 0x1016: case 0x1014:
                case 0x101A: case 0x1024: case 0x1004: case 0x1006:
                case 0x004A: case 0x0026: case 0x0010: case 0x1000:
                case 0x1012: case 0x1018:
                    return SPI(action, 0, out v, 0) ? (v == 0 ? 0 : 1) : -1;
                default: return -1;
            }
        }
        public static int GetWindowAnimation() {
            ANIMATIONINFO a = new ANIMATIONINFO();
            a.cbSize = (uint)Marshal.SizeOf(typeof(ANIMATIONINFO));
            return SPIAnim(0x0048, a.cbSize, ref a, 0) ? (a.iMinAnimate == 0 ? 0 : 1) : -1;
        }
        public static string PowerStatus() {
            POWERSTATUS p;
            if (!GetSystemPowerStatus(out p)) return "Unknown";
            string ac = p.ACLineStatus == 0 ? "Battery" : p.ACLineStatus == 1 ? "AC" : "Unknown supply";
            string saver = p.SystemStatusFlag == 0 ? "Off" : p.SystemStatusFlag == 1 ? "On" : "Unknown";
            return ac + "; Energy/Battery Saver flag=" + saver;
        }
    }
}
'@
    }
    $native=$true
} catch { Write-Host 'Native GET helper unavailable; native-only rows will be UNKNOWN.' -ForegroundColor Yellow }
function Check-SPI([string]$Name,[uint32]$Action,[string]$Note='') {
    if (!$native) { Add-Check $Name 'unavailable' 'Off' 'UNKNOWN' $Note; return }
    $v=[G15ReadOnly.Native]::GetFlag($Action)
    if ($v -eq 0) { Add-Check $Name 'Off' 'Off' 'MATCH' $Note }
    elseif ($v -eq 1) { Add-Check $Name 'On' 'Off' 'DIFF' $Note }
    else { Add-Check $Name 'GET failed' 'Off' 'UNKNOWN' $Note }
}

$section='01 - Individual visual effects'
$desktop='HKCU:\Control Panel\Desktop'
$adv='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$dwm='HKCU:\Software\Microsoft\Windows\DWM'
Check-SPI 'Animate controls and elements' 0x1042
if ($native) {
    $a=[G15ReadOnly.Native]::GetWindowAnimation()
    if ($a -eq 0) { Add-Check 'Minimize/maximize animation' 'Off' 'Off' 'MATCH' }
    elseif ($a -eq 1) { Add-Check 'Minimize/maximize animation' 'On' 'Off' 'DIFF' }
    else { Add-Check 'Minimize/maximize animation' 'Unknown' 'Off' 'UNKNOWN' }
} else { Add-Check 'Minimize/maximize animation' 'Unknown' 'Off' 'UNKNOWN' }
Check-Reg 'Taskbar animations' $adv 'TaskbarAnimations' 0 '0 (Off)'
Check-Reg 'Enable Peek' $dwm 'EnableAeroPeek' 0 '0 (Off)'
Check-SPI 'Menu animation' 0x1002
Check-SPI 'Menu fade (rather than slide)' 0x1012 'Has no effect if menu animation is disabled.'
Check-SPI 'Tooltip animation' 0x1016
Check-SPI 'Tooltip fade (rather than slide)' 0x1018 'Has no effect if tooltip animation is disabled.'
Check-SPI 'Fade out menu items after clicking' 0x1014
Check-SPI 'Mouse pointer shadow' 0x101A
Check-SPI 'Show shadows under windows' 0x1024 'Win32 drop-shadow preference; DWM may render separately.'
Check-Reg 'Show thumbnails instead of icons' $adv 'IconsOnly' 1 '1 (icons only)'
Check-Reg 'Translucent selection rectangle' $adv 'ListviewAlphaSelect' 0 '0 (Off)'
Check-SPI 'Show window contents while dragging' 0x0026
Check-SPI 'Slide open combo boxes' 0x1004
Check-SPI 'Smooth-scroll list boxes' 0x1006
Check-SPI 'Smooth edges of screen fonts' 0x004A 'Primarily affects drawing, not a motionless desktop.'
Check-Reg 'Desktop icon-label shadows' $adv 'ListviewShadow' 0 '0 (Off)'
Check-Reg 'VisualFXSetting (preset)' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' $null '2=performance, 3=custom' 'Individual effects are authoritative.'
Check-Reg 'UserPreferencesMask (raw)' $desktop 'UserPreferencesMask' $null 'Observe, not overwrite' 'CTT and Raphire can write different masks.'
Check-Reg 'FontSmoothing registry (raw)' $desktop 'FontSmoothing' '0' '0 (Off)' 'Native GET above is the current-session reading.'
Check-Reg 'Transparency effects' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'EnableTransparency' 0 '0 (Off)'
Check-Reg 'Wallpaper mode (raw)' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers' 'BackgroundType' @(0,1) '0=picture or 1=solid' '2=slideshow; 3=Spotlight on supported builds.'
Check-SPI 'Screen saver active' 0x0010
Check-Reg 'Dynamic Lighting' 'HKCU:\Software\Microsoft\Lighting' 'AmbientLightingEnabled' 0 '0 (Off, if unused)'
Check-Reg 'Explorer preview handlers allowed' $adv 'ShowPreviewHandlers' $null 'Review' 'Not a reliable indicator of preview-pane visibility.'
Manual 'Explorer preview pane' 'Off' 'File Explorer > View > Show > Preview pane; no Explorer window is opened.'
Check-Reg 'Snap windows preserved' $desktop 'WindowArrangementActive' '1' '1 (On)'
Check-Reg 'Snap Assist' $adv 'SnapAssist' $null 'Preserve' 'Do not change your snapping preferences.'

$section='02 - Preloading, AI, search and cloud'
Check-Reg 'Explorer prelaunch GPO' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer' 'DisableFileExplorerPrelaunch' 1 '1 (Off)' 'Policy applicability on Home is not guaranteed.'
Check-Reg 'Explorer prelaunch MDM' 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\FileExplorer' 'DisableFileExplorerPrelaunch' 1 '1 (Off)' 'Only if configured; Home may not honor this.'
Manual 'Explorer window-preloading UI' 'Unchecked, if offered' 'Explorer > Options > View; absence of policy does not mean preloading is on.'
Check-Reg 'Office Startup Boost policy' 'HKCU:\Software\Policies\Microsoft\Office\16.0\Word\Options' 'prewarmadminallowed' 0 '0 (blocked)' 'Policy only; user preference may differ.'
$word='HKCU:\Software\Microsoft\Office\16.0\Word\Options'
try {
    $wk=Get-Item -LiteralPath $word -ErrorAction Stop
    foreach($n in $wk.GetValueNames() | Where-Object { $_ -match 'prewarm|startup.?boost' }) {
        Check-Reg "Word: $n" $word $n $null 'Startup Boost Off' 'Raw relevant preference; do not infer undocumented values.'
    }
} catch {}
Manual 'Office Startup Boost UI' 'Off' 'Word > File > Options > General > Startup options, if present. No Office process launched.'
Check-Task '\Microsoft\Office\' 'Office Startup Boost*' 'Off if unused' 'Disabled'
Check-Task '\Microsoft\Office\' 'Office Automatic Updates 2.0' 'Preserve updates' 'Enabled'
Check-Service 'ClickToRunSvc' 'Manual (existing preference)' 'Manual'
Check-Service 'WSAIFabricSvc' 'Disabled if AI unused' 'Disabled'
Check-Service 'WSearch' 'Disabled (existing preference)' 'Disabled'
Check-Service 'DiagTrack' 'Disabled (existing preference)' 'Disabled'
Check-Reg 'Recall saving snapshots policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 '1 (blocked)'
Check-Reg 'Recall removal policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'AllowRecallEnablement' 0 '0 (blocked)'
Check-Reg 'Recall snapshots policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'TurnOffSavingSnapshots' 1 '1 (Off)'
Check-Reg 'Click to Do policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableClickToDo' 1 '1 (Off)'
Check-Reg 'Settings Agent policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableSettingsAgent' 1 '1 (Off)'
Check-Reg 'Telemetry policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0 '0 requested' 'Effective diagnostic-data floor depends on Windows edition.'
Check-Reg 'Cross-device resume policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableCdp' 0 '0 (restricted if unused)' 'CDP policy is broader than CrossDeviceResume; not a direct proof.'
Check-Reg 'Cross-device experiences policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableMmx' 0 '0 (restricted if unused)'
Check-Process 'Cross-device resume' @('CrossDeviceResume','CrossDeviceService') 'Not resident if unused'
Check-Reg 'Storage Sense global policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\StorageSense' 'AllowStorageSenseGlobal' 0 '0 (Off)'
Check-Reg 'Storage Sense preference' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' '01' 0 '0 (Off)'
Check-Reg 'Windows settings sync policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\SettingSync' 'DisableSettingSync' 2 '2 (blocked if unused)' 'Not proof of Windows Backup switches.'
Check-Reg 'Settings sync local policy (raw)' 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SettingSync' 'SyncPolicy' $null 'Review'
Manual 'Windows Backup: Remember my apps' 'Off if unused' 'Settings > Accounts > Windows backup.'
Manual 'Windows Backup: Remember my preferences' 'Off if unused' 'Settings > Accounts > Windows backup.'
Check-Task '\Microsoft\Windows\CloudRestore\' 'Backup' 'Review if cloud backup unused'
Check-Task '\Microsoft\Windows\DiskFootprint\' 'StorageSense' 'Review if Storage Sense Off'
Check-Task '\Microsoft\Windows\UsageAndQualityInsights\' 'UsageAndQualityInsights-MaintenanceTask' 'Keep Disabled' 'Disabled'
foreach ($n in @('ModelCachingIdle','ModelCachingLimit','ModelCachingUpdate')) {
    Check-Task '\Microsoft\Windows\WindowsAI\ClickToDo\' $n 'Keep Disabled' 'Disabled'
}
Check-Task '\Microsoft\Windows\WindowsAI\Recall\' 'InitialConfiguration' 'Keep Disabled' 'Disabled'
Check-Task '\Microsoft\Windows\WindowsAI\Settings\' 'InitialConfiguration' 'Keep Disabled' 'Disabled'
Check-Task '\Microsoft\Windows\WindowsAI\Recall\' 'PolicyConfiguration' 'Preserve policy enforcement' 'Enabled'
Check-Reg 'App background global policy' 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' 'LetAppsRunInBackground' 2 '2 (Force Deny)' 'Home applicability and desktop apps differ.'
$bg='HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'
Check-Reg 'Background apps user preference' $bg 'GlobalUserDisabled' 1 '1 (Off)' 'Not a universal desktop-app blocker.'
try {
    $known=0; $allowed=0; $unknown=0
    foreach($k in @(Get-ChildItem -LiteralPath $bg -ErrorAction Stop)) {
        $r1=Read-Reg $k.PSPath 'Disabled'
        $r2=Read-Reg $k.PSPath 'DisabledByUser'
        if ($r1.State -eq 'FOUND' -or $r2.State -eq 'FOUND') {
            $known++
            if ($r1.Value -ne 1 -and $r2.Value -ne 1) {
                $allowed++
                Add-Check ("Per-app background: "+$k.PSChildName) ("Disabled=$($r1.Value); DisabledByUser=$($r2.Value)") 'Review if not used' 'REVIEW' 'Stored flags only; app may not be running.'
            }
        } else {$unknown++}
    }
    Add-Check 'Per-app background flags summary' "$known explicit; $allowed not denied; $unknown unspecified" 'Deny only unneeded apps' 'REVIEW' 'Not a package inventory; does not establish actual permissions.'
} catch { Add-Check 'Per-app background flags' 'not readable/present' 'Review selectively' 'UNKNOWN' }

$section='03 - Helium and remaining browser activity'
# Only preference JSON; never read history, cookies, passwords or extensions.
function Read-JsonFile([string]$Path) {
    try {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            return (Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop)
        }
    } catch {}
    return $null
}
function Json-Value($Obj,[string]$Dotted) {
    $cur=$Obj
    foreach ($piece in $Dotted.Split('.')) {
        if ($null -eq $cur) { return $null }
        $prop=$cur.PSObject.Properties[$piece]
        if ($null -eq $prop) { return $null }
        $cur=$prop.Value
    }
    return $cur
}
function Browser-Pref($Obj,[string]$Label,[string]$Key,$Expected,[string]$Target) {
    $v=Json-Value $Obj $Key
    if ($null -eq $v) { Add-Check $Label 'not set/readable' $Target 'UNKNOWN' $Key; return }
    $s='REVIEW'
    if ($null -ne $Expected) {
        if ([string]$v -eq [string]$Expected) {$s='MATCH'} else {$s='DIFF'}
    }
    Add-Check $Label (Show-Value $v) $Target $s ("Stored Chromium preference: "+$Key)
}
$roots=@(
    (Join-Path $env:LOCALAPPDATA 'imput\Helium\User Data'),
    (Join-Path $env:LOCALAPPDATA 'Helium\User Data'),
    (Join-Path $env:LOCALAPPDATA 'Helium\Application\User Data')
) | Select-Object -Unique
$found=0
foreach($root in $roots) {
    if (!(Test-Path -LiteralPath $root -PathType Container)) { continue }
    $found++
    $local=Read-JsonFile (Join-Path $root 'Local State')
    Browser-Pref $local 'Helium background mode (Local State)' 'background_mode.enabled' $false 'False (Off)'
    Browser-Pref $local 'Helium hardware acceleration (Local State)' 'hardware_acceleration_mode.enabled' $true 'True (On)'
    Browser-Pref $local 'Helium Energy Saver state' 'performance_tuning.battery_saver_mode.state' $null 'On if supported'
    Browser-Pref $local 'Helium Memory Saver state' 'performance_tuning.high_efficiency_mode.state' $null 'On if supported'
    $profiles=@(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$' })
    foreach($profile in $profiles) {
        $pr=Read-JsonFile (Join-Path $profile.FullName 'Preferences')
        Browser-Pref $pr "Helium $($profile.Name): background mode" 'background_mode.enabled' $false 'False (Off)'
        Browser-Pref $pr "Helium $($profile.Name): page preload" 'net.network_prediction_options' 2 '2 (Never; Chromium)'
        Browser-Pref $pr "Helium $($profile.Name): hardware acceleration" 'hardware_acceleration_mode.enabled' $true 'True (On)'
        Browser-Pref $pr "Helium $($profile.Name): Energy Saver" 'performance_tuning.battery_saver_mode.state' $null 'On if offered'
        Browser-Pref $pr "Helium $($profile.Name): Memory Saver" 'performance_tuning.high_efficiency_mode.state' $null 'On if offered'
    }
}
if (!$found) { Manual 'Helium preference files' 'Background off; preload off; savers on; GPU acceleration on' 'Standard Helium profile folders not found; portable/custom profile may be elsewhere.' }
Manual 'Helium effective performance settings' 'Verify if build offers them' 'Stored Chromium values may be absent, overridden, or unsupported by Helium.'
# This Dell's earlier audit showed Helium actually runs as chrome.exe.
$chromium=@(Get-Process -Name chrome,helium -ErrorAction SilentlyContinue)
$heliumCount=0; $otherCount=0; $unknownCount=0
foreach($proc in $chromium) {
    try {
        $processPath=$proc.Path
        if ($proc.ProcessName -eq 'helium' -or ($processPath -and $processPath -match '(?i)\\Helium\\')) { $heliumCount++ }
        elseif ($processPath) { $otherCount++ }
        else { $unknownCount++ }
    } catch { $unknownCount++ }
}
Add-Check 'Helium (incl. chrome.exe)' "$heliumCount matching; $unknownCount unclassified" 'Zero when browser closed' 'REVIEW' 'Identified by executable path; not CPU utilization.'
Add-Check 'Other chrome.exe processes' "$otherCount matching; $unknownCount unclassified" 'Zero when not in use' 'REVIEW'
Check-Process 'Edge / Brave' @('msedge','brave') 'Zero when not in use' 
Check-Process 'WebView2 consumers' @('msedgewebview2') 'Review active consumer; preserve runtime'
Check-Process 'Search Host' @('SearchHost','SearchApp','SearchIndexer') 'Review; search UI may be resident'
Check-Process 'Office' @('WINWORD','EXCEL','POWERPNT','OfficeClickToRun') 'No unnecessary resident apps'
Check-Process 'TextInputHost (preserve)' @('TextInputHost') 'Do not remove'
foreach($hive in @('HKLM','HKCU')) {
    $edge="${hive}:\SOFTWARE\Policies\Microsoft\Edge"
    $chrome="${hive}:\SOFTWARE\Policies\Google\Chrome"
    Check-Reg "$hive Edge background mode" $edge 'BackgroundModeEnabled' 0 '0 (Off)'
    Check-Reg "$hive Edge startup boost" $edge 'StartupBoostEnabled' 0 '0 (Off)'
    Check-Reg "$hive Chrome background mode" $chrome 'BackgroundModeEnabled' 0 '0 (Off)' 'Chrome policies do not establish Helium effective settings.'
}
Check-Service 'edgeupdate' 'Preserve update capability'
Check-Service 'edgeupdatem' 'Preserve update capability'
Check-Task '\' 'MicrosoftEdgeUpdateTaskMachine*' 'Preserve WebView2 updates'
Check-Task '\Microsoft\EdgeUpdate\' '*' 'Preserve WebView2 updates'
$wvDirs=@()
foreach($base in @(${env:ProgramFiles(x86)},$env:ProgramFiles,$env:LOCALAPPDATA)) {
    if ($base) { $dir=Join-Path $base 'Microsoft\EdgeWebView\Application'; if (Test-Path -LiteralPath $dir -PathType Container) {$wvDirs+=$dir} }
}
if ($wvDirs.Count) { Add-Check 'WebView2 runtime directory' 'Found' 'Preserve runtime' 'REVIEW' 'Directory presence is not a functional runtime test.' }
else { Add-Check 'WebView2 runtime directory' 'Not found in typical locations' 'Preserve runtime' 'UNKNOWN' }

$section='04 - Audio, Bluetooth, WSL and OEM activity'
$render='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
try {
    $active=0
    foreach($ep in @(Get-ChildItem -LiteralPath $render -ErrorAction Stop)) {
        $r=Read-Reg $ep.PSPath 'DeviceState'
        if ($r.State -ne 'FOUND' -or $r.Value -ne 1) { continue }
        $active++
        $friendly=Read-Reg ($ep.PSPath+'\Properties') '{a45c254e-df1c-4efd-8020-67d146a850e0},14'
        $name=$ep.PSChildName
        if ($friendly.State -eq 'FOUND') {$name=[string]$friendly.Value}
        Check-Reg "Audio enhancements: $name" ($ep.PSPath+'\FxProperties') '{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5' 1 '1 (system effects disabled)' 'Endpoint property proxy; verify in Sound settings. Active means available, not playing.'
    }
    if (!$active) { Add-Check 'Audio output endpoints' 'No enabled render endpoints found' 'Review' 'UNKNOWN' }
} catch { Add-Check 'Audio endpoint enhancements' 'Registry unavailable' 'Off if acceptable' 'UNKNOWN' }
Manual 'Audio enhancements / spatial sound (selected device)' 'Off if unused' 'Settings > System > Sound > active output. Spatial sound configuration is endpoint-specific.'
Check-Service 'RtkAudioUniversalService' 'Preserve Realtek driver/support'
Check-Service 'IntelAudioService' 'Preserve Intel audio'
Check-Service 'Audiosrv' 'Preserve audio service'
Check-Service 'AudioEndpointBuilder' 'Preserve endpoints'
Check-Service 'IgoAudioService' 'Review optional enhancement component'
Check-Process 'Windows audio engine' @('audiodg') 'Preserve; assess only during sound playback'
Check-Service 'PIEServiceNew' 'Investigate only; preserve Wi-Fi'
Check-Service 'bthserv' 'Preserve Bluetooth support'
Manual 'Bluetooth radio' 'Off when unused' 'Radio state cannot be inferred from bthserv; check Quick Settings.'
foreach($key in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run')) {
    try {
        $k=Get-Item -LiteralPath $key -ErrorAction Stop
        $names=@($k.GetValueNames() | Where-Object { $_ -match 'Realtek|Rtk|RAVCpl|RAVBg' -or ([string]$k.GetValue($_)) -match 'Realtek|RtkAud|RAVCpl|RAVBg' })
        Add-Check "Realtek startup entries ($($key.Split(':')[0]))" ($names.Count.ToString()+' matching entries') 'No optional startup utility' 'REVIEW' ($names -join ', ')
    } catch { Add-Check "Realtek startup entries ($($key.Split(':')[0]))" 'key missing/unreadable' 'Review' 'UNKNOWN' }
}
Check-Process 'Realtek optional tray processes' @('RtkNGUI64','RAVCpl64','RAVBg64') 'None if unused'
Check-Service 'WSLService' 'Preserve WSL'
Check-Service 'LxssManager' 'Preserve if installed'
Check-Service 'vmcompute' 'Preserve virtualization'
Check-Service 'hns' 'Preserve virtualization networking'
Check-Process 'WSL VM / host processes' @('VmmemWSL','Vmmem','wslhost','wsl','wslrelay','wslservice') 'No unnecessary VM when finished'
$wslcfg=Join-Path $env:USERPROFILE '.wslconfig'
try {
    if (Test-Path -LiteralPath $wslcfg -PathType Leaf) {
        $lines=@(Get-Content -LiteralPath $wslcfg -ErrorAction Stop | Where-Object { $_ -match '^\s*(vmIdleTimeout|instanceIdleTimeout|autoMemoryReclaim)\s*=' })
        if ($lines.Count) {
            foreach($ln in $lines) { Add-Check 'WSL config (raw)' $ln.Trim() 'Default/intentional idle timeout' 'REVIEW' 'No distro started.' }
        } else { Add-Check 'WSL idle settings' 'No explicit timeout/reclaim keys' 'Preserve defaults' 'DEFAULT' }
    } else { Add-Check 'WSL config' '.wslconfig absent' 'Preserve defaults' 'DEFAULT' }
} catch { Add-Check 'WSL config' 'unreadable' 'Preserve' 'UNKNOWN' }
try {
    $cs=Get-CimInstance -ClassName Win32_ComputerSystem -Property HypervisorPresent -ErrorAction Stop
    Add-Check 'Hypervisor present' ([string]$cs.HypervisorPresent) 'True (preserve WSL2 support)' 'REVIEW' 'Narrow read-only WMI query; no VM launched.'
} catch { Add-Check 'Hypervisor present' 'unavailable' 'Preserve WSL2 support' 'UNKNOWN' }
Manual 'WSL distribution autostart' 'No unused startup distro' 'Checker never runs wsl.exe. Review startup launchers if a VM remains resident.'
Check-Process 'Afterburner / RTSS / GPU monitoring' @('MSIAfterburner','RTSS','HWiNFO64','GPU-Z') 'None during idle except intentional tools'
Check-Task '\' 'GPU-Undervolt-Startup' 'Preserve chosen startup task' 'Enabled'
Check-Service 'NvContainerLocalSystem' 'Preserve chosen NVIDIA configuration; do not change driver'
Check-Process 'NVIDIA App / overlay (optional)' @('NVIDIA app','NVIDIA Share','NVIDIA Overlay','nvcontainer') 'Review if active; no GPU hardware query'

$section='05 - Power plan and efficiency safeguards'
$powercfg=Join-Path $env:SystemRoot 'System32\powercfg.exe'
try {
    $activePlan=@(& $powercfg /getactivescheme 2>&1)
    Add-Check 'Active power plan' ($activePlan -join ' ') 'Dell G15 Daily Low Power r14' 'REVIEW'
} catch { Add-Check 'Active power plan' 'unavailable' 'r14' 'UNKNOWN' }
$index=@{}
try {
    $raw=@(& $powercfg /qh SCHEME_CURRENT 2>&1)
    if ($LASTEXITCODE -ne 0) { throw 'powercfg query failed' }
    $guid=$null
    foreach($line in $raw) {
        $str=[string]$line
        if ($str -match '^\s*Power Setting GUID:\s+([0-9a-fA-F-]{36})') {
            $guid=$Matches[1].ToLowerInvariant(); $index[$guid]=@{}
        } elseif ($guid -and $str -match '^\s*Current (AC|DC) Power Setting Index:\s*0x([0-9a-fA-F]+)') {
            $side=$Matches[1]; $hex=$Matches[2]; $index[$guid][$side]=[Convert]::ToUInt32($hex,16)
        }
    }
} catch { Write-Host 'Power setting indexes unavailable.' -ForegroundColor Yellow }
function Check-Power([string]$Name,[string]$Guid,$AC=$null,$DC=$null,[string]$Note='') {
    $v=$index[$Guid]
    $target='Report only'
    if ($null -ne $AC -and $null -ne $DC) { $target="$AC / $DC" }
    if ($null -eq $v -or !$v.ContainsKey('AC') -or !$v.ContainsKey('DC')) {
        Add-Check $Name 'not returned/parsed' $target 'UNKNOWN' $Note; return
    }
    $s='REVIEW'
    if ($null -ne $AC -and $null -ne $DC) {
        if ($v['AC'] -eq $AC -and $v['DC'] -eq $DC) {$s='MATCH'} else {$s='DIFF'}
    }
    Add-Check $Name ("{0} / {1}" -f $v['AC'],$v['DC']) $target $s $Note
}
# Values are AC / DC decimal indexes, as in the recorded r14 review.
Check-Power 'EPP' '36687f9e-e3a5-4dbf-b1dc-15eb381c6863' 60 72
Check-Power 'EPP class 1' '36687f9e-e3a5-4dbf-b1dc-15eb381c6864' 60 72
Check-Power 'Min CPU state (%)' '893dee8e-2bef-41e0-89c6-b55d0929964c' 0 0
Check-Power 'Min CPU state class 1 (%)' '893dee8e-2bef-41e0-89c6-b55d0929964d' 0 0
Check-Power 'Max CPU state (%)' 'bc5038f7-23e0-4960-96da-33abaf5935ec' 99 99
Check-Power 'Max CPU state class 1 (%)' 'bc5038f7-23e0-4960-96da-33abaf5935ed' 99 99
Check-Power 'Processor performance boost mode' 'be337238-0d82-4146-a960-4f3749d470c7' 0 0
Check-Power 'Processor idle disable' '5d76a2ca-e8c0-402f-a133-2158492d58ad' 0 0 '0 permits CPU idle states.'
Check-Power 'Core parking min (%)' '0cc5b647-c1df-4637-891a-dec35c318583' 4 4 'Recorded Windows normalization; 0 may also be intentional.'
Check-Power 'Core parking min class 1 (%)' '0cc5b647-c1df-4637-891a-dec35c318584' 0 0
Check-Power 'Core parking max (%)' 'ea062031-0e34-4ff1-9b6d-eb1059334028' 100 100
Check-Power 'Core parking max class 1 (%)' 'ea062031-0e34-4ff1-9b6d-eb1059334029' 100 100
Check-Power 'Autonomous mode' '8baa4a8a-14c6-4451-8e8b-14bdbd197537' 1 1
Check-Power 'Device Idle Policy' '4faab71a-92e5-4726-b531-224559672d19' 1 1
Check-Power 'PCIe ASPM link state' 'ee12f906-d277-404b-b6da-e5fa1a576df5' 2 2
Check-Power 'USB selective suspend' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' 1 1
Check-Power 'Wi-Fi power saving' '12bbebe6-58d6-4636-95bb-3217ef867c1a' 3 3
Check-Power 'NVMe primary idle timeout (ms)' 'd639518a-e56d-4345-8af2-b9f32fb26109' 100 100
Check-Power 'NVMe secondary idle timeout (ms)' 'd3d55efd-c1ff-424e-9dc3-441be7833010' 1000 1000
Check-Power 'NVMe primary transition latency tolerance (ms)' 'fc95af4d-40e7-4b6d-835a-56d131dbc80e' 100 200
Check-Power 'NVMe secondary transition latency tolerance (ms)' 'dbc9e238-6de9-49e3-92cd-8c2b4946b472' 200 200
Check-Power 'Display-off timeout (s)' '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e' 0 0 'Your explicit Never preference.'
Check-Power 'Sleep timeout (s)' '29f6c1db-86da-48c5-9fdb-f2b67b1f44da' 0 0 'Your explicit Never preference.'
Check-Power 'Wake timer policy' 'bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d' $null $null 'Preserve intentional policy.'
Check-Power 'Stored display brightness (%)' 'aded5e82-b909-4619-9949-f5d71dac0bcb' $null $null 'Plan value, may differ from actual brightness.'
Check-Power 'Adaptive brightness (stored)' 'fbd9aa66-9553-4097-ba44-ed6e9d65eab8' $null $null 'Not proof of content-adaptive brightness.'
Check-Power 'Energy Saver policy (raw)' '5c5bb349-ad29-4ee2-9d0b-2b25270f7a81' $null $null 'Not the current Energy Saver state.'
$pwr='HKLM:\SYSTEM\CurrentControlSet\Control\Power'
$over="$pwr\User\PowerSchemes"
$eco='961cc777-2547-4f9d-8174-7d86181b8a7a'
Check-Reg 'AC power mode overlay' $over 'ActiveOverlayAcPowerScheme' $eco 'Best power efficiency GUID' 'Stored AC overlay.'
Check-Reg 'DC power mode overlay' $over 'ActiveOverlayDcPowerScheme' $eco 'Best power efficiency GUID' 'Stored DC overlay.'
Check-Reg 'Power Throttling disabled override' "$pwr\PowerThrottling" 'PowerThrottlingOff' 0 '0 or default' 'Absent = no explicit disabling override here.' -DefaultOK
Check-Reg 'User-presence QoS disabled override' "$pwr\PowerThrottling" 'DisableUserPresenceQos' 0 '0 or default' 'Absent = no explicit disabling override here.' -DefaultOK
Check-Reg 'Policy Power Throttling disabled override' 'HKLM:\SOFTWARE\Policies\Microsoft\Power\PowerThrottling' 'PowerThrottlingOff' 0 '0 or default' 'No disabling override at this path.' -DefaultOK
if ($native) { Add-Check 'Energy Saver current status' ([G15ReadOnly.Native]::PowerStatus()) 'On during battery if suitable' 'REVIEW' 'Current system flag, not always-on preference.' }
else { Add-Check 'Energy Saver current status' 'unknown' 'On during battery if suitable' 'UNKNOWN' }
Manual 'Energy Saver automatic/always-on preference' 'Battery use (if acceptable)' 'Settings > System > Power & battery > Energy saver; current flag alone does not establish preference.'
Manual 'Actual internal display refresh rate' '60 Hz' 'Settings > Display > Advanced display; no GPU enumeration/polling.'
Manual 'Current brightness' 'Lowest comfortable' 'Check display slider; no brightness driver polling.'
Manual 'Keyboard backlight' 'Off / shortest timeout' 'Dell BIOS or keyboard control; not queried.'
Manual 'Content-adaptive brightness' 'Battery only if acceptable' 'Settings > Display > Brightness; may be unsupported.'

$section='06 - Graphics, memory, storage and compatibility'
$mpo=Read-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode'
if ($mpo.State -eq 'MISSING') { Add-Check 'MPO disable override' '(not set)' 'Preserve default' 'DEFAULT' 'Absence is not a hardware MPO test.' }
elseif ($mpo.State -eq 'FOUND') {
    $st='REVIEW'; if ($mpo.Value -eq 5) {$st='DIFF'}
    Add-Check 'MPO disable override' (Show-Value $mpo.Value) 'Not 5; default preferred' $st '5 is the common MPO disable workaround; other values require interpretation.'
} else { Add-Check 'MPO disable override' 'unreadable' 'Preserve MPO' 'UNKNOWN' }
Check-Reg 'Graphics driver DisableOverlays' 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'DisableOverlays' 0 '0 or default' 'Not a proof of hardware-plane use.' -DefaultOK
$gpath='HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
try {
    $gk=Get-Item -LiteralPath $gpath -ErrorAction Stop
    $num=0
    foreach($n in $gk.GetValueNames()) {
        if ($n -notmatch '(?i)helium|chrome|msedge|brave|codium|mpv|word|excel|powerpnt|afterburner|nvidia|wsl|terminal|globalsettings') { continue }
        $num++
        $v=[string]$gk.GetValue($n)
        $short=Split-Path -Leaf $n
        if (!$short) {$short=$n}
        $note='GpuPreference=1 power saving; 2 high performance; 0/default OS choice. Not proof of actual GPU.'
        Add-Check "Graphics preference: $short" $v 'Power saving for everyday apps' 'REVIEW' $note
    }
    if (!$num) { Add-Check 'Graphics preferences for everyday apps' 'No matching explicit preferences' 'Review if needed' 'DEFAULT' 'Windows chooses GPU.' }
} catch { Add-Check 'Graphics preferences' 'key not available' 'Review if needed' 'UNKNOWN' }
Manual 'Actual RTX 3050 D3 idle residency' 'dGPU asleep when unused' 'No GPU software launched or hardware queried, so this cannot wake the GPU to check it.'
Check-Reg 'Pagefile configuration' 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'PagingFiles' $null 'Preserve a configured pagefile'
try {
    $trim=@(& (Join-Path $env:SystemRoot 'System32\fsutil.exe') behavior query DisableDeleteNotify 2>&1)
    if ($LASTEXITCODE -eq 0) { Add-Check 'SSD TRIM policy' ($trim -join ' | ') 'DisableDeleteNotify=0' 'REVIEW' '0 allows TRIM notifications; not a disk benchmark.' }
    else { Add-Check 'SSD TRIM policy' 'query denied/failed' 'DisableDeleteNotify=0' 'UNKNOWN' }
} catch { Add-Check 'SSD TRIM policy' 'query unavailable' 'DisableDeleteNotify=0' 'UNKNOWN' }
try {
    $boot=@(& (Join-Path $env:SystemRoot 'System32\bcdedit.exe') /enum '{current}' 2>&1)
    if ($LASTEXITCODE -eq 0) {
        $timer=@($boot | Select-String -Pattern '^\s*(useplatformclock|useplatformtick|disabledynamictick|tscsyncpolicy)\s+')
        if ($timer.Count) { Add-Check 'BCD timer overrides' ($timer -join '; ') 'No forced timer tweaks' 'REVIEW' }
        else { Add-Check 'BCD timer overrides' 'No matching explicit overrides' 'Preserve defaults' 'DEFAULT' }
        $hyper=@($boot | Select-String -Pattern '^\s*hypervisorlaunchtype\s+')
        Add-Check 'Hypervisor boot configuration' ($hyper -join '; ') 'Preserve WSL support' 'REVIEW' 'Absent can mean default; not actual runtime state.'
    } else { Add-Check 'BCD timers / hypervisor' 'query denied/failed' 'Preserve' 'UNKNOWN' }
} catch { Add-Check 'BCD timers / hypervisor' 'query unavailable' 'Preserve' 'UNKNOWN' }
try {
    $rawSleep=@(& $powercfg /a 2>&1)
    if ($LASTEXITCODE -eq 0) {
        Add-Check 'Available sleep states' (($rawSleep | Select-Object -First 30) -join ' ') 'Preserve supported S0; do not force S3' 'REVIEW'
    } else { Add-Check 'Available sleep states' 'unavailable' 'Preserve' 'UNKNOWN' }
} catch { Add-Check 'Available sleep states' 'unavailable' 'Preserve' 'UNKNOWN' }
foreach($query in @('/requests','/waketimers')) {
    try {
        $out=@(& $powercfg $query 2>&1)
        if ($LASTEXITCODE -eq 0) { Add-Check "powercfg $query" ($out -join ' ') 'Review unexpected activity' 'REVIEW' 'Read-only snapshot; no request overrides.' }
        else { Add-Check "powercfg $query" 'query denied/failed' 'Review' 'UNKNOWN' }
    } catch { Add-Check "powercfg $query" 'query unavailable' 'Review' 'UNKNOWN' }
}
Manual 'Physical CPU package C-state residency / GPU D3' 'Deep idle when unused' 'No hardware polling, timer tuning, or resident monitoring.'
Manual 'Process CPU affinity / RAM-cleaner software' 'Do not force E-core affinity; no resident cleaners' 'No broad process/service inventory; not inferred from a process name.'

# Display complete results, including uncertain rows. Output only to the console.
Write-Host ''
foreach($group in @($rows | Group-Object Section)) {
    Write-Host $group.Name -ForegroundColor Cyan
    $group.Group | Select-Object Check,Current,Target,Status,Note | Format-Table -AutoSize -Wrap | Out-String -Width 200 | Write-Host
}
Write-Host '========== SUMMARY ==========' -ForegroundColor Cyan
$rows | Group-Object Status | Sort-Object Name | Select-Object Name,Count | Format-Table -AutoSize | Out-String | Write-Host
Write-Host 'DIFF rows are candidates, not instructions to apply. UNKNOWN/REVIEW/MANUAL require interpretation.' -ForegroundColor Yellow
Write-Host 'Completed. No settings changed; no applications launched; no report saved.' -ForegroundColor Green
