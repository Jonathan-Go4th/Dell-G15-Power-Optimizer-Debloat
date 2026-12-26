#requires -Version 5.1

<#
.SYNOPSIS
    NUCLEAR: aggressive, reversible feature and background-service suppression for Dell G15 5530 / Windows 11.

.DESCRIPTION
    This script targets active optional components found in the audit:
      * Reports the OEM-protected Intel Graphics Software service but leaves it unchanged
      * Windows/OEM telemetry, diagnostic uploads, and optional background services
      * Supported diagnostic-data, cross-device, activity-history and consumer-content settings
      * Entire Windows Search UI, search indexing, Widgets, app background execution, browser background mode
      * Optional Xbox, print/scan, device-resume, sync, location and discovery features
      * Exact optional task targets, including bounded SYSTEM fallback for four specific protected AI/insights tasks
      * No permanent process watcher; restart required for user-service templates and policies

    EXPECTED LOSSES: Win+S and Start type-to-search, printing/scanning, Widgets,
    Windows background app notifications/sync, Xbox/Game Bar recording and device resume.
    Run apps via Start pinned/all apps, Win+R, Explorer or PowerShell.
    It does not uninstall Appx packages, drivers, services, or scheduled tasks.
    Keeps boot/logon, input, graphics, thermal/power management, network, audio,
    Defender, Firewall, Windows Update, WSL/Hyper-V, WinGet and GPU-Undervolt-Startup.
    Some processes can still be launched by Windows; no unsupported binary tampering,
    ACL takeovers, permanent killing loops, or zero-process/zero-watt claims.
    For four exact tasks only, an Access Denied changing Enabled state triggers an
    on-demand SYSTEM task executing Windows schtasks.exe directly; it is removed
    after verification. The same fallback is available for rollback.
    It does not delete files or development tools.
    Apply journals only attempted changes and backs up their prior state.
    Each failed target is restored independently; successful debloating is retained.
    Failures are reported with a nonzero exit status. RestoreLatest explicitly undoes
    the latest run. Existing AllowTelemetry=0 is never raised during Apply.
    Recall policies remain read-only because changing them can delete snapshots.

.EXAMPLE
    .\G15-Precision-Debloat.ps1 -Preview

.EXAMPLE
    .\G15-Precision-Debloat.ps1 -Apply

.EXAMPLE
    .\G15-Precision-Debloat.ps1 -Diagnose

.EXAMPLE
    .\G15-Precision-Debloat.ps1 -RestoreLatest
#>

[CmdletBinding(DefaultParameterSetName = 'Preview')]
param(
    [Parameter(ParameterSetName = 'Preview')]
    [switch]$Preview,

    [Parameter(Mandatory, ParameterSetName = 'Apply')]
    [switch]$Apply,

    [Parameter(ParameterSetName = 'Apply')]
    [Parameter(ParameterSetName = 'Preview')]
    [switch]$KeepOutlook,

    [Parameter(ParameterSetName = 'Apply')]
    [Parameter(ParameterSetName = 'Preview')]
    [switch]$KeepLockScreen,

    [Parameter(Mandatory, ParameterSetName = 'Diagnose')]
    [switch]$Diagnose,

    [Parameter(Mandatory, ParameterSetName = 'RestoreLatest')]
    [switch]$RestoreLatest,

    [Parameter(Mandatory, ParameterSetName = 'RestoreFrom')]
    [ValidateNotNullOrEmpty()]
    [string]$RestoreFrom
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$ScriptVersion = '1.3.1'
$StateRoot = Join-Path $env:ProgramData 'G15-Precision-Debloat'

$ProtectedServiceNotes = @(
    [pscustomobject]@{
        Name        = 'IntelGraphicsSoftwareService'
        Reason      = 'OEM-protected on this machine (Access denied even when elevated); deliberately left unchanged.'
    }
)

# Explicit targets only. Missing services are skipped; no wildcard service disabling.
$AllServiceTargets = @(
    [pscustomobject]@{ Name='DiagTrack'; StartupType='Disabled'; Reason='Connected User Experiences and Telemetry collection/upload.' },
    [pscustomobject]@{ Name='diagnosticshub.standardcollector.service'; StartupType='Disabled'; Reason='Optional diagnostics hub collector; profiling sessions may need it.' },
    [pscustomobject]@{ Name='dptftcs'; StartupType='Disabled'; Reason='Intel Dynamic Tuning telemetry only; ipfsvc and thermal control preserved.' },
    [pscustomobject]@{ Name='InventorySvc'; StartupType='Disabled'; Reason='Inventory and compatibility appraisal collection; compatibility assessment reduced.' },
    [pscustomobject]@{ Name='wuqisvc'; StartupType='Disabled'; Reason='Microsoft Usage and Quality Insights collection.' },
    [pscustomobject]@{ Name='WerSvc'; StartupType='Disabled'; Reason='Windows crash/problem report collection and upload; automated error solutions unavailable.' },
    [pscustomobject]@{ Name='wercplsupport'; StartupType='Disabled'; Reason='Problem Reports Control Panel support.' },
    [pscustomobject]@{ Name='CDPSvc'; StartupType='Disabled'; Reason='Cross-device/nearby shared experiences; standalone Bluetooth and USB retained.' },
    [pscustomobject]@{ Name='MapsBroker'; StartupType='Disabled'; Reason='Downloaded offline maps management; automatic offline map updates disabled.' },
    [pscustomobject]@{ Name='RetailDemo'; StartupType='Disabled'; Reason='Retail demonstration mode.' },
    [pscustomobject]@{ Name='WMPNetworkSvc'; StartupType='Disabled'; Reason='Windows Media Player network media sharing.' },
    [pscustomobject]@{ Name='PushToInstall'; StartupType='Disabled'; Reason='Remote app push installation from other devices.' },
    [pscustomobject]@{ Name='PhoneSvc'; StartupType='Disabled'; Reason='Phone integration; Phone Link features may be unavailable.' },
    [pscustomobject]@{ Name='TrkWks'; StartupType='Disabled'; Reason='Tracking links to files across computers on a network.' },
    [pscustomobject]@{ Name='wisvc'; StartupType='Disabled'; Reason='Windows Insider management; stable Windows Update retained.' },
    [pscustomobject]@{ Name='DellConnectedServiceDelivery'; StartupType='Disabled'; Reason='Optional Dell connected-service delivery; support integrations unavailable.' },
    [pscustomobject]@{ Name='DellTechHub'; StartupType='Disabled'; Reason='Optional Dell support/diagnostic backend; Dell support integrations unavailable.' },
    [pscustomobject]@{ Name='SupportAssistAgent'; StartupType='Disabled'; Reason='Optional Dell SupportAssist monitoring and remote support backend.' },
    [pscustomobject]@{ Name='DDVDataCollector'; StartupType='Disabled'; Reason='Dell Data Vault collection.' },
    [pscustomobject]@{ Name='DDVRulesProcessor'; StartupType='Disabled'; Reason='Dell Data Vault processing.' },
    [pscustomobject]@{ Name='DDVCollectorSvcApi'; StartupType='Disabled'; Reason='Dell Data Vault collector API.' }
)
$ServiceTargets = @($AllServiceTargets)

# These names are accepted only when restoring backups made by older versions.
# They are never included in a new Preview or Apply plan.
$LegacyRestoreServiceNames = @('NvContainerLocalSystem', 'NvTelemetryContainer')

$TaskTargets = @(
    [pscustomobject]@{
        Path   = '\Microsoft\Office\'
        Name   = 'Office Actions Server'
        Reason = 'Optional Office actions/background integration; core Office and update tasks are preserved.'
    },
    [pscustomobject]@{
        Path   = '\Microsoft\Office\'
        Name   = 'Office Background Push Maintenance'
        Reason = 'Optional Office background push maintenance; Office automatic updates are preserved.'
    },
    [pscustomobject]@{
        Path   = '\Microsoft\Office\'
        Name   = 'Office Performance Monitor'
        Reason = 'Optional Office performance-monitoring task; updates and Click-to-Run are preserved.'
    }
)

# Exact path/name pairs. Update, security, certificate, driver and MDM tasks are excluded.
$TaskTargets += @(
    [pscustomobject]@{ Path='\Microsoft\Windows\Application Experience\'; Name='Microsoft Compatibility Appraiser'; Reason='Compatibility inventory/appraisal collection.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Application Experience\'; Name='Microsoft Compatibility Appraiser Exp'; Reason='Compatibility inventory/appraisal collection.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Application Experience\'; Name='ProgramDataUpdater'; Reason='Application inventory collection.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Application Experience\'; Name='MareBackup'; Reason='Application experience inventory task; compatibility assessment reduced.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Application Experience\'; Name='StartupAppTask'; Reason='Startup application inventory.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Customer Experience Improvement Program\'; Name='Consolidator'; Reason='Customer Experience Improvement Program reporting.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Customer Experience Improvement Program\'; Name='UsbCeip'; Reason='USB Customer Experience Improvement Program reporting.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Customer Experience Improvement Program\'; Name='KernelCeipTask'; Reason='Legacy kernel Customer Experience Improvement Program reporting.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Feedback\Siuf\'; Name='DmClient'; Reason='Feedback solicitation.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Feedback\Siuf\'; Name='DmClientOnScenarioDownload'; Reason='Feedback scenario downloads.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Windows Error Reporting\'; Name='QueueReporting'; Reason='Queued crash and error report uploads.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\DiskDiagnostic\'; Name='Microsoft-Windows-DiskDiagnosticDataCollector'; Reason='Disk diagnostic data collection; disk repair tasks retained.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\DiskFootprint\'; Name='Diagnostics'; Reason='Storage diagnostic collection; Storage Sense retained.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Diagnosis\'; Name='Scheduled'; Reason='Scheduled diagnostic analysis; automatic troubleshooting reduced.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Diagnosis\'; Name='UnexpectedCodepath'; Reason='Unexpected-code-path diagnostics; automatic troubleshooting reduced.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Diagnosis\'; Name='RecommendedTroubleshootingScanner'; Reason='Recommended troubleshooting scanner.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\DUSM\'; Name='dusmtask'; Reason='Data usage statistics maintenance.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\PI\'; Name='Sqm-Tasks'; Reason='Software quality metrics.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Sustainability\'; Name='SustainabilityTelemetry'; Reason='Sustainability telemetry; power-plan settings retained.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Flighting\FeatureConfig\'; Name='UsageDataFlushing'; Reason='Feature usage data flushing.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Flighting\FeatureConfig\'; Name='UsageDataReceiver'; Reason='Feature usage data reception.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Flighting\FeatureConfig\'; Name='UsageDataReporting'; Reason='Feature usage reporting.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Flighting\FeatureConfig\'; Name='BootstrapUsageDataReporting'; Reason='Feature bootstrap usage reporting.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\PerformanceTrace\'; Name='ShowFeedbackToast'; Reason='Performance feedback prompts.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Maps\'; Name='MapsToastTask'; Reason='Offline maps notifications.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Maps\'; Name='MapsUpdateTask'; Reason='Offline maps updates.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Windows Media Sharing\'; Name='UpdateLibrary'; Reason='Media sharing library updates.' }
)

$ProtectedTaskNotes = @(
    [pscustomobject]@{
        Path   = '\Microsoft\Windows\UsageAndQualityInsights\'
        Name   = 'UsageAndQualityInsights-MaintenanceTask'
        Reason = 'Windows-protected on this machine; left unchanged. The associated wuqisvc service is targeted separately.'
    },
    [pscustomobject]@{
        Path   = '\Microsoft\Windows\WindowsAI\ClickToDo\'
        Name   = 'ModelCachingLimit'
        Reason = 'Windows-protected on this machine; left unchanged. Current Click to Do policy is reported below.'
    },
    [pscustomobject]@{
        Path   = '\Microsoft\Windows\WindowsAI\ClickToDo\'
        Name   = 'ModelCachingUpdate'
        Reason = 'Windows-protected on this machine; left unchanged. Current Click to Do policy is reported below.'
    }
)

# Diagnostic data: https://learn.microsoft.com/windows/privacy/configure-windows-diagnostic-data-in-your-organization
# Recall effects: https://learn.microsoft.com/windows/client-management/mdm/policy-csp-windowsai
# All = local setting supported on Home too; policy targets retain edition filtering.
$RegistryTargets = @(
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='EnableCdp'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable cross-device shared experiences.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='EnableActivityFeed'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable activity feed.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='PublishUserActivities'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable publishing user activities.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='UploadUserActivities'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable uploading user activities.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name='DisableWindowsConsumerFeatures'; Type='DWord'; Value=1; Editions='Enterprise'; MinBuild=0; Reason='Disable consumer promotions and suggested app provisioning.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'; Name='DisableConsumerAccountStateContent'; Type='DWord'; Value=1; Editions='Enterprise'; MinBuild=0; Reason='Disable consumer account promotional content.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo'; Name='DisabledByGroupPolicy'; Type='DWord'; Value=1; Editions='Business'; MinBuild=0; Reason='Disable Windows advertising identifier.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name='AllowTelemetry'; Type='DWord'; Value=1; Editions='Business'; MinBuild=0; Reason='Lowest supported diagnostic-data policy: 0 on Enterprise/Education, 1 on Pro.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name='DoNotShowFeedbackNotifications'; Type='DWord'; Value=1; Editions='Business'; MinBuild=0; Reason='Suppress feedback requests.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name='LimitDiagnosticLogCollection'; Type='DWord'; Value=1; Editions='Business'; MinBuild=22000; Reason='Block additional optional diagnostic log collection.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name='LimitDumpCollection'; Type='DWord'; Value=1; Editions='Business'; MinBuild=22000; Reason='Limit optional diagnostic dump collection.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat'; Name='AITEnable'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Turn off application impact telemetry.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'; Name='Disabled'; Type='DWord'; Value=1; Editions='All'; MinBuild=0; Reason='Disable Windows Error Reporting.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy'; Name='TailoredExperiencesWithDiagnosticDataEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Turn off diagnostic-data-based tailored experiences for this user.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; Name='Enabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Turn off advertising identifier for this user.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\InputPersonalization'; Name='RestrictImplicitTextCollection'; Type='DWord'; Value=1; Editions='All'; MinBuild=0; Reason='Restrict implicit typing data collection for this user.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\InputPersonalization'; Name='RestrictImplicitInkCollection'; Type='DWord'; Value=1; Editions='All'; MinBuild=0; Reason='Restrict implicit ink collection for this user.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Siuf\Rules'; Name='NumberOfSIUFInPeriod'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Disable feedback solicitation for this user.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Siuf\Rules'; Name='PeriodInNanoSeconds'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Set feedback solicitation frequency to never.' }
)

# Read-only: a reversible registry backup cannot recover deleted Recall snapshots.
$ReportedAIValues = @('DisableClickToDo', 'AllowRecallEnablement', 'DisableAIDataAnalysis')

function Get-CurrentUserSid {
    return [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
}

# Preservation affects only new Apply/Preview plans; original restore allowlists
# remain intact for both historical and newly written journals.
function Get-RunServiceTargets {
    foreach ($target in $ServiceTargets) {
        if ($KeepOutlook -and $target.Name -in @('WSearch','ClickToRunSvc')) { continue }
        $target
    }
}

function Get-RunTaskTargets {
    foreach ($target in $TaskTargets) {
        if ($KeepOutlook -and $target.Path -eq '\Microsoft\Office\' -and
            $target.Name -in @('Office Actions Server','Office Background Push Maintenance','Office Performance Monitor')) { continue }
        $target
    }
}

function Test-PreservedRegistryTarget($Target) {
    if ($KeepOutlook) {
        if ($Target.Name -eq 'Start' -and $Target.Path -in @(
            'HKLM:\SYSTEM\CurrentControlSet\Services\OneSyncSvc',
            'HKLM:\SYSTEM\CurrentControlSet\Services\PimIndexMaintenanceSvc',
            'HKLM:\SYSTEM\CurrentControlSet\Services\UnistoreSvc',
            'HKLM:\SYSTEM\CurrentControlSet\Services\UserDataSvc')) { return $true }
        if ($Target.Path -eq 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' -and
            $Target.Name -eq 'LetAppsRunInBackground') { return $true }
        if ($Target.Path -eq 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' -and
            $Target.Name -eq 'DisableSearch') { return $true }
    }
    if ($KeepOutlook -or $KeepLockScreen) {
        if ($Target.Path -eq 'HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications' -and
            $Target.Name -eq 'ToastEnabled') { return $true }
        if ($Target.Path -eq 'HKCU:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications' -and
            $Target.Name -eq 'NoToastApplicationNotification') { return $true }
        if ($Target.Path -eq 'HKLM:\SYSTEM\CurrentControlSet\Services\WpnUserService' -and
            $Target.Name -eq 'Start') { return $true }
    }
    return $false
}

function Get-ApplicableRegistryTargets {
    $windows = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $business = $windows.EditionID -match '^(Professional|Enterprise|Education|IoTEnterprise)'
    $enterprise = $windows.EditionID -match '^(Enterprise|Education|IoTEnterprise)'
    foreach ($target in $RegistryTargets) {
        if (Test-PreservedRegistryTarget $target) { continue }
        if ($target.MinBuild -gt [int]$windows.CurrentBuildNumber) { continue }
        if ($target.Name -eq 'Start' -and $target.Path -like 'HKLM:\SYSTEM\CurrentControlSet\Services\*') {
            if (-not (Test-Path -LiteralPath $target.Path)) { continue }
            $templateState = Get-RegistryValueState -Path $target.Path -Name 'Start'
            if (-not $templateState.ValueExists -or $templateState.Kind -ne 'DWord') { continue }
        }
        if ($target.Editions -eq 'Business' -and -not $business) { continue }
        if ($target.Editions -eq 'Enterprise' -and -not $enterprise) { continue }
        $copy = $target.PSObject.Copy()
        if ($copy.Name -eq 'AllowTelemetry') {
            $copy.Value = if ($enterprise) { 0 } else { 1 }
            $existing = Get-RegistryValueState -Path $copy.Path -Name $copy.Name
            # Pro does not support diagnostic-data-off, but must not overwrite a
            # pre-existing stricter preference. This is not a zero-telemetry claim.
            if ($existing.ValueExists -and $existing.Kind -eq 'DWord' -and $existing.Value -eq 0) {
                $copy.Value = 0
            }
        }
        $copy
    }
}

function Write-Section {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-Host (' {0}' -f $Title) -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Administrator {
    if (-not (Test-Administrator)) {
        throw 'This action requires an elevated PowerShell window (Run as administrator).'
    }
}

function Get-ServiceStartupType {
    param([Parameter(Mandatory)][string]$Name)

    $escaped = $Name.Replace("'", "''")
    $item = Get-CimInstance -ClassName Win32_Service -Filter "Name='$escaped'" -ErrorAction Stop
    switch ($item.StartMode) {
        'Auto'     { return 'Automatic' }
        'Manual'   { return 'Manual' }
        'Disabled' { return 'Disabled' }
        default    { return [string]$item.StartMode }
    }
}

function Get-RegistryValueState {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name
    )

    $state = [ordered]@{
        Path        = $Path
        Name        = $Name
        ValueExists = $false
        Value       = $null
        Kind        = $null
    }

    if (Test-Path -LiteralPath $Path) {
        $key = Get-Item -LiteralPath $Path
        if ($key.GetValueNames() -contains $Name) {
            $state.ValueExists = $true
            $state.Value = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
            $state.Kind = $key.GetValueKind($Name).ToString()
        }
    }

    return [pscustomobject]$state
}

function Get-TaskOrNull {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name
    )

    # Loading Task Scheduler through CIM can pause for several seconds on the
    # first call. Cache one complete snapshot instead of issuing many separate
    # provider calls during Preview, backup, and Apply.
    if (-not $script:TaskCacheLoaded) {
        $script:TaskCache = @(Get-ScheduledTask -ErrorAction Stop)
        $script:TaskCacheLoaded = $true
    }

    return $script:TaskCache |
        Where-Object { ($_.TaskPath -eq $Path) -and ($_.TaskName -eq $Name) } |
        Select-Object -First 1
}

function Clear-TaskCache {
    $script:TaskCache = @()
    $script:TaskCacheLoaded = $false
}

$script:TaskCache = @()
$script:TaskCacheLoaded = $false

function Get-PostUpdatePlan {
    Clear-TaskCache
    $script:PlanIssues = @()
    $computer = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    if ($computer.Model -notmatch 'G15\s+5530' -or $cpu.Name -notmatch 'i5-13450HX') {
        throw "This policy targets G15 5530 / i5-13450HX, detected $($computer.Model), $($cpu.Name)."
    }
    $plan = New-Object System.Collections.Generic.List[object]
    foreach ($target in @(Get-RunServiceTargets)) {
        $service = Get-Service -Name $target.Name -ErrorAction SilentlyContinue
        if ($null -eq $service) { continue }
        $mode = Get-ServiceStartupType -Name $target.Name
        # New Office target is startup-only: an on-demand running service is valid.
        if ($target.Name -eq 'ClickToRunSvc' -and $mode -eq $target.StartupType) { continue }
        if ($mode -eq $target.StartupType -and $service.Status -eq 'Stopped') { continue }
        $dependents = @($service.DependentServices | Where-Object { $_.Status -ne 'Stopped' })
        if ($dependents.Count -gt 0) {
            $message = "Skipped $($target.Name): running dependents: $($dependents.Name -join ', ')."
            $script:PlanIssues += $message
            Write-Warning $message
            continue
        }
        if ($service.Status -notin @('Running', 'Stopped')) {
            $message = "Skipped $($target.Name): wait for the service to settle, then retry."
            $script:PlanIssues += $message
            Write-Warning $message
            continue
        }
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\{0}' -f $target.Name
        $before = [pscustomobject]@{
            Name=$target.Name; StartupType=$mode; Status=$service.Status.ToString()
            DelayedAutoState=(Get-RegistryValueState -Path $key -Name 'DelayedAutoStart')
        }
        $plan.Add([pscustomobject]@{Kind='Service'; Name=$target.Name; Before=$before; Desired=$target.StartupType})
    }
    foreach ($target in @(Get-RunTaskTargets)) {
        $task = Get-TaskOrNull -Path $target.Path -Name $target.Name
        if ($null -eq $task -or -not $task.Settings.Enabled) { continue }
        $before = [pscustomobject]@{Path=$target.Path; Name=$target.Name; Enabled=$true}
        $plan.Add([pscustomobject]@{Kind='Task'; Name=$target.Name; Before=$before; Desired='Disabled'})
    }
    foreach ($target in @(Get-ApplicableRegistryTargets)) {
        $before = Get-RegistryValueState -Path $target.Path -Name $target.Name
        # New Realtek startup-only target: remove just the audited Run value.
        if ($target.Type -eq 'Remove') {
            if (-not $before.ValueExists) { continue }
            if ($target.Path -ne 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -or
                $target.Name -ne 'RtkAudUService' -or
                $before.Kind -notin @('String','ExpandString') -or
                [string]$before.Value -notmatch '^"?[A-Za-z]:\\Windows\\System32\\DriverStore\\FileRepository\\realtekservice\.inf_amd64_[0-9a-f]+\\RtkAudUService64\.exe"?\s+-background\s*$') {
                $message = "Skipped $($target.Name): Run value does not match the audited Realtek background command."
                $script:PlanIssues += $message
                Write-Warning $message
                continue
            }
            $plan.Add([pscustomobject]@{Kind='Registry'; Name=$target.Name; Before=$before; Desired=$target.Value})
            continue
        }
        if ($before.ValueExists -and $before.Kind -eq 'DWord' -and $before.Value -eq $target.Value) { continue }
        $plan.Add([pscustomobject]@{Kind='Registry'; Name=$target.Name; Before=$before; Desired=$target.Value})
    }
    return $plan.ToArray()
}

function Save-PostUpdateState {
    param([Parameter(Mandatory)]$State,[Parameter(Mandatory)][string]$File)
    $temp = "$File.tmp"
    $State | Export-Clixml -LiteralPath $temp -Depth 12
    $check = Import-Clixml -LiteralPath $temp
    if ($check.SchemaVersion -ne 2 -or $check.Id -ne $State.Id) { throw 'State backup verification failed.' }
    Move-Item -LiteralPath $temp -Destination $File -Force
}

function Assert-PostUpdateEntry {
    param([Parameter(Mandatory)]$Entry)
    switch ($Entry.Kind) {
        'Service' {
            if ($Entry.Name -notin @($AllServiceTargets.Name + $LegacyRestoreServiceNames) -or $Entry.Before.Name -ne $Entry.Name -or
                $Entry.Before.StartupType -notin @('Automatic','Manual','Disabled') -or
                $Entry.Before.Status -notin @('Running','Stopped') -or
                $Entry.Before.DelayedAutoState.Path -ne ('HKLM:\SYSTEM\CurrentControlSet\Services\'+$Entry.Name) -or
                $Entry.Before.DelayedAutoState.Name -ne 'DelayedAutoStart') { throw 'Invalid service restore entry.' }
        }
        'Task' {
            # Older journals retain the two account-picture entries even when
            # their failed attempts were rolled back. Keep those journals valid.
            $restoreTargets = @($TaskTargets) + @($LegacyRestoreTaskTargets)
            if ($Entry.Name -notin @($restoreTargets | ForEach-Object Name) -or
                $Entry.Before.Name -ne $Entry.Name -or
                @($restoreTargets | Where-Object { $_.Path -eq $Entry.Before.Path -and $_.Name -eq $Entry.Name }).Count -ne 1) { throw 'Invalid task restore entry.' }
        }
        'Registry' {
            if ($Entry.Name -ne $Entry.Before.Name -or @($RegistryTargets | Where-Object { $_.Path -eq $Entry.Before.Path -and $_.Name -eq $Entry.Before.Name }).Count -ne 1) {
                throw 'Invalid registry restore entry.'
            }
        }
        default { throw 'Unknown restore entry.' }
    }
}

function Assert-EntryUnchanged {
    param([Parameter(Mandatory)]$Entry)
    Assert-PostUpdateEntry -Entry $Entry
    switch ($Entry.Kind) {
        'Service' {
            $service = Get-Service -Name $Entry.Name -ErrorAction Stop
            if ((Get-ServiceStartupType $Entry.Name) -ne $Entry.Before.StartupType -or
                $service.Status.ToString() -ne $Entry.Before.Status) {
                throw "Service $($Entry.Name) changed since planning; retry."
            }
            if (@($service.DependentServices | Where-Object { $_.Status -ne 'Stopped' }).Count) {
                throw "Service $($Entry.Name) now has running dependents; retry after closing them."
            }
            $actual = Get-RegistryValueState -Path $Entry.Before.DelayedAutoState.Path -Name 'DelayedAutoStart'
            $before = $Entry.Before.DelayedAutoState
        }
        'Task' {
            $task = Get-ScheduledTask -TaskPath $Entry.Before.Path -TaskName $Entry.Name -ErrorAction Stop
            if ([bool]$task.Settings.Enabled -ne [bool]$Entry.Before.Enabled) {
                throw "Task $($Entry.Name) changed since planning; retry."
            }
            return
        }
        'Registry' {
            $actual = Get-RegistryValueState -Path $Entry.Before.Path -Name $Entry.Name
            $before = $Entry.Before
        }
    }
    if ($actual.ValueExists -ne $before.ValueExists -or
        ($actual.ValueExists -and ($actual.Kind -ne $before.Kind -or
        (ConvertTo-Json -InputObject $actual.Value -Compress) -ne (ConvertTo-Json -InputObject $before.Value -Compress)))) {
        throw "Registry state for $($Entry.Name) changed since planning; retry."
    }
}


# v2.2.0: The SYSTEM action is intentionally restricted to these four exact paths.
# No caller-supplied executable, script, arbitrary arguments, or task path can
# be passed to the SYSTEM action. It invokes only the installed schtasks.exe.
$SystemFallbackTargets = @(
    [pscustomobject]@{ Path='\Microsoft\Windows\UsageAndQualityInsights\'; Name='UsageAndQualityInsights-MaintenanceTask' },
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\ClickToDo\'; Name='ModelCachingLimit' },
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\ClickToDo\'; Name='ModelCachingUpdate' },
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\Settings\'; Name='InitialConfiguration' }
)

function Get-SystemFallbackTarget {
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][string]$Name)
    return $SystemFallbackTargets | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name } | Select-Object -First 1
}

function Test-TaskAccessDenied {
    param([Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$Record)
    if ($Record.CategoryInfo.Category -eq 'PermissionDenied') { return $true }
    $exception = $Record.Exception
    while ($null -ne $exception) {
        if ($exception -is [System.UnauthorizedAccessException] -or $exception.HResult -eq -2147024891) {
            return $true
        }
        if ($exception.PSObject.Properties['NativeErrorCode'] -and
            [string]$exception.NativeErrorCode -eq 'AccessDenied') { return $true }
        $exception = $exception.InnerException
    }
    return (("$($Record.FullyQualifiedErrorId) $($Record.Exception.Message)") -match '(?i)(0x80070005|E_ACCESSDENIED|access (is )?denied)')
}

function Invoke-SystemTaskStateChange {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][bool]$Enabled
    )
    Assert-Administrator
    $allowed = Get-SystemFallbackTarget -Path $Path -Name $Name
    if ($null -eq $allowed) { throw 'SYSTEM fallback rejected: task is not on the four-task allowlist.' }
    $fullName = $allowed.Path + $allowed.Name
    $operation = if ($Enabled) { '/ENABLE' } else { '/DISABLE' }
    $systemDir = [Environment]::GetFolderPath([Environment+SpecialFolder]::System)
    $exe = Join-Path $systemDir 'schtasks.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Windows schtasks.exe not found.' }

    # Random, non-reused on-demand helper. No trigger, no PowerShell payload,
    # no script file, no task ACL changes, and no executable from a writable path.
    $helperName = 'G15-Debloat-System-' + [guid]::NewGuid().ToString('N')
    $rootPath = '\'
    $action = New-ScheduledTaskAction -Execute $exe -Argument ('/Change /TN "{0}" {1}' -f $fullName,$operation)
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Seconds 45)
    $helper = $null
    $cleanupError = $null
    if (@(Get-ScheduledTask -TaskPath $rootPath -ErrorAction Stop | Where-Object TaskName -eq $helperName).Count -ne 0) {
        throw 'Unexpected SYSTEM helper name collision; no task changed.'
    }
    Write-Host "  SYSTEM fallback: $operation $fullName (temporary task $helperName)" -ForegroundColor Cyan
    try {
        # No -Force: never overwrite an unrelated task.
        $helper = Register-ScheduledTask -TaskPath $rootPath -TaskName $helperName -Action $action -Principal $principal -Settings $settings -Description 'Temporary G15 debloat allowlisted task state change; no automatic trigger.' -ErrorAction Stop
        $initial = Get-ScheduledTaskInfo -InputObject $helper -ErrorAction Stop
        Start-ScheduledTask -InputObject $helper -ErrorAction Stop
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $finished = $false
        $info = $null
        do {
            Start-Sleep -Milliseconds 500
            $live = Get-ScheduledTask -TaskPath $rootPath -TaskName $helperName -ErrorAction Stop
            $info = Get-ScheduledTaskInfo -InputObject $live -ErrorAction Stop
            if ($info.LastRunTime -ne $initial.LastRunTime -and $live.State -notin @('Running','Queued') -and $info.LastTaskResult -ne 267009) {
                $finished = $true
                break
            }
        } while ($timer.Elapsed.TotalSeconds -lt 75)
        if (-not $finished) { throw "SYSTEM helper timed out: $helperName." }
        if ($info.LastTaskResult -ne 0) {
            throw ("SYSTEM helper failed with result {0}; target may be protected even against SYSTEM." -f $info.LastTaskResult)
        }
        # Verify the actual target independently from the helper exit status.
        $actual = Get-ScheduledTask -TaskPath $allowed.Path -TaskName $allowed.Name -ErrorAction Stop
        if ([bool]$actual.Settings.Enabled -ne $Enabled) {
            throw "SYSTEM helper returned success but $fullName did not verify."
        }
        Write-Host "  SYSTEM verified: Enabled=$Enabled : $fullName" -ForegroundColor Green
    }
    finally {
        # Check the root listing even if registration failed after creating the task.
        # Stop a timed-out instance before unregistering it.
        try {
            $live = Get-ScheduledTask -TaskPath $rootPath -ErrorAction Stop | Where-Object TaskName -eq $helperName | Select-Object -First 1
            if ($null -ne $live) {
                if ($live.State -in @('Running','Queued')) {
                    Stop-ScheduledTask -InputObject $live -ErrorAction Stop
                    $stopTimer = [Diagnostics.Stopwatch]::StartNew()
                    do {
                        Start-Sleep -Milliseconds 250
                        $live = Get-ScheduledTask -TaskPath $rootPath -TaskName $helperName -ErrorAction Stop
                    } while ($live.State -in @('Running','Queued') -and $stopTimer.Elapsed.TotalSeconds -lt 10)
                    if ($live.State -in @('Running','Queued')) { throw 'Helper did not stop before cleanup.' }
                }
                Unregister-ScheduledTask -InputObject $live -Confirm:$false -ErrorAction Stop
            }
            if (@(Get-ScheduledTask -TaskPath $rootPath -ErrorAction Stop | Where-Object TaskName -eq $helperName).Count -ne 0) {
                throw 'Temporary helper still registered.'
            }
            Write-Host "  SYSTEM helper removed: $helperName" -ForegroundColor DarkGray
        }
        catch {
            $cleanupError = $_.Exception.Message
            Write-Warning "Temporary task cleanup failed for \$helperName : $cleanupError. Inspect and remove that exact task in Task Scheduler before retrying."
        }
        if ($null -ne $cleanupError) { throw "SYSTEM helper cleanup incomplete ($helperName): $cleanupError" }
    }
}

function Set-DebloatTaskEnabled {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][bool]$Enabled
    )
    $task = Get-ScheduledTask -TaskPath $Path -TaskName $Name -ErrorAction Stop
    if ([bool]$task.Settings.Enabled -eq $Enabled) { return }
    try {
        if ($Enabled) { Enable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null }
        else { Disable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null }
    }
    catch {
        $allowed = Get-SystemFallbackTarget -Path $Path -Name $Name
        if ($null -eq $allowed -or -not (Test-TaskAccessDenied -Record $_)) { throw }
        # Do not retry if the first command changed the state before reporting an error.
        $current = Get-ScheduledTask -TaskPath $Path -TaskName $Name -ErrorAction Stop
        if ([bool]$current.Settings.Enabled -ne $Enabled) {
            Invoke-SystemTaskStateChange -Path $allowed.Path -Name $allowed.Name -Enabled $Enabled
        }
    }
    $actual = Get-ScheduledTask -TaskPath $Path -TaskName $Name -ErrorAction Stop
    if ([bool]$actual.Settings.Enabled -ne $Enabled) { throw "Task state did not verify: $Path$Name (expected Enabled=$Enabled)." }
}

function Invoke-PostUpdateEntry {
    param([Parameter(Mandatory)]$Entry)
    switch ($Entry.Kind) {
        'Service' {
            Assert-PostUpdateEntry -Entry $Entry
            $target = $AllServiceTargets | Where-Object Name -eq $Entry.Name | Select-Object -First 1
            if ($Entry.Desired -ne $target.StartupType) { throw 'Unexpected desired service startup.' }
            if ((Get-ServiceStartupType $Entry.Name) -ne $Entry.Desired) {
                Set-Service -Name $Entry.Name -StartupType $Entry.Desired -ErrorAction Stop
            }
            # Office is the sole startup-only service target. Preserve its current
            # running state to avoid interrupting active Office use or servicing.
            if ($Entry.Name -eq 'ClickToRunSvc') {
                if ((Get-ServiceStartupType $Entry.Name) -ne $Entry.Desired) { throw "Office service startup did not verify." }
                return
            }
            if ((Get-Service -Name $Entry.Name).Status -ne 'Stopped') { Stop-Service -Name $Entry.Name -ErrorAction Stop }
            (Get-Service -Name $Entry.Name).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(15))
            if ((Get-ServiceStartupType $Entry.Name) -ne $Entry.Desired) { throw "Service $($Entry.Name) startup did not verify." }
        }
        'Task' {
            Assert-PostUpdateEntry -Entry $Entry
            if ($Entry.Desired -ne 'Disabled') { throw 'Unexpected desired task state.' }
            Set-DebloatTaskEnabled -Path $Entry.Before.Path -Name $Entry.Name -Enabled $false
        }
        'Registry' {
            $target = $RegistryTargets | Where-Object { $_.Path -eq $Entry.Before.Path -and $_.Name -eq $Entry.Name } | Select-Object -First 1
            if ($target.Type -eq 'Remove') {
                if ($Entry.Desired -ne $target.Value -or
                    $target.Path -ne 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -or
                    $target.Name -ne 'RtkAudUService') { throw 'Unexpected startup-entry removal target.' }
                Remove-ItemProperty -LiteralPath $Entry.Before.Path -Name $Entry.Before.Name -ErrorAction Stop
                $actual = Get-RegistryValueState -Path $Entry.Before.Path -Name $Entry.Before.Name
                if ($actual.ValueExists) { throw 'Realtek startup-entry removal did not verify.' }
                return
            }
            $target = $target.PSObject.Copy()
            $target.Value = $Entry.Desired
            Set-RegistryTarget -Target $target
            $actual = Get-RegistryValueState -Path $Entry.Before.Path -Name $Entry.Name
            if (-not $actual.ValueExists -or $actual.Kind -ne 'DWord' -or $actual.Value -ne $Entry.Desired) { throw 'Policy write did not verify.' }
        }
    }
}

function Restore-PostUpdateEntry {
    param([Parameter(Mandatory)]$Entry)
    switch ($Entry.Kind) {
        'Registry' {
            Restore-RegistryState -Item $Entry.Before
            $actual = Get-RegistryValueState -Path $Entry.Before.Path -Name $Entry.Name
            if ($actual.ValueExists -ne $Entry.Before.ValueExists -or
                ($actual.ValueExists -and ($actual.Kind -ne $Entry.Before.Kind -or
                (ConvertTo-Json -InputObject $actual.Value -Compress) -ne (ConvertTo-Json -InputObject $Entry.Before.Value -Compress)))) {
                throw 'Registry restoration did not verify.'
            }
        }
        'Task' {
            Assert-PostUpdateEntry -Entry $Entry
            Set-DebloatTaskEnabled -Path $Entry.Before.Path -Name $Entry.Name -Enabled ([bool]$Entry.Before.Enabled)
        }
        'Service' {
            # Office Apply only changes startup configuration; undo only that.
            if ($Entry.Name -eq 'ClickToRunSvc') {
                Set-Service -Name $Entry.Name -StartupType $Entry.Before.StartupType -ErrorAction Stop
                Restore-RegistryState -Item $Entry.Before.DelayedAutoState
                if ((Get-ServiceStartupType $Entry.Name) -ne $Entry.Before.StartupType) { throw 'Office service startup restoration did not verify.' }
                return
            }
            $startupForRestore = if ($Entry.Before.StartupType -eq 'Disabled' -and $Entry.Before.Status -eq 'Running') { 'Manual' } else { $Entry.Before.StartupType }
            Set-Service -Name $Entry.Name -StartupType $startupForRestore -ErrorAction Stop
            Restore-RegistryState -Item $Entry.Before.DelayedAutoState
            if ($Entry.Before.Status -eq 'Running' -and (Get-Service $Entry.Name).Status -ne 'Running') {
                Start-Service $Entry.Name -ErrorAction Stop
            }
            if ($Entry.Before.Status -eq 'Stopped' -and (Get-Service $Entry.Name).Status -ne 'Stopped') {
                Stop-Service $Entry.Name -ErrorAction Stop
            }
            (Get-Service $Entry.Name).WaitForStatus($Entry.Before.Status,[TimeSpan]::FromSeconds(15))
            if ($startupForRestore -ne $Entry.Before.StartupType) {
                Set-Service -Name $Entry.Name -StartupType $Entry.Before.StartupType -ErrorAction Stop
            }
            if ((Get-ServiceStartupType $Entry.Name) -ne $Entry.Before.StartupType) { throw 'Service restoration did not verify.' }
        }
    }
}

function Restore-PostUpdateState {
    param([Parameter(Mandatory)][string]$StateFile)
    $state = Import-Clixml -LiteralPath $StateFile
    if ($state.SchemaVersion -ne 2 -or $state.ComputerName -ne $env:COMPUTERNAME) { throw 'Backup schema or computer mismatch.' }
    if ($state.Restored) { Write-Host 'This backup was already restored.'; return }
    foreach ($entry in $state.Entries) { Assert-PostUpdateEntry -Entry $entry }
    if (@($state.Entries | Where-Object { $_.Kind -eq 'Registry' -and $_.Before.Path -like 'HKCU:*' }).Count -gt 0) {
        if (-not $state.PSObject.Properties['UserSid'] -or $state.UserSid -ne (Get-CurrentUserSid)) {
            throw 'This backup contains user settings; restore it using the same Windows account that applied it.'
        }
    }
    $indices = @($state.Attempted)
    [array]::Reverse($indices)
    foreach ($i in $indices) {
        if ([int]$i -lt 0 -or [int]$i -ge @($state.Entries).Count) { throw 'Invalid journal index.' }
    }
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($i in $indices) {
        try { Restore-PostUpdateEntry -Entry $state.Entries[[int]$i] }
        catch { $errors.Add("$($state.Entries[[int]$i].Name): $($_.Exception.Message)") }
    }
    if ($errors.Count) { throw ("Restore incomplete; keep backup and retry:`n" + ($errors -join "`n")) }
    $state.Restored = $true
    $state.Result = 'Restored'
    Save-PostUpdateState -State $state -File $StateFile
    Write-Host "Restored and verified: $StateFile" -ForegroundColor Green
    Write-Host 'Restart Windows before measuring again.'
}

function Set-RegistryTarget {
    param([Parameter(Mandatory)]$Target)

    if (-not (Test-Path -LiteralPath $Target.Path)) {
        New-Item -Path $Target.Path -Force | Out-Null
    }

    New-ItemProperty -LiteralPath $Target.Path -Name $Target.Name -PropertyType $Target.Type `
        -Value $Target.Value -Force | Out-Null
}

function Restore-RegistryState {
    param([Parameter(Mandatory)]$Item)

    if ($Item.ValueExists) {
        if (-not (Test-Path -LiteralPath $Item.Path)) {
            New-Item -Path $Item.Path -Force | Out-Null
        }
        New-ItemProperty -LiteralPath $Item.Path -Name $Item.Name -PropertyType $Item.Kind `
            -Value $Item.Value -Force | Out-Null
    }
    elseif (Test-Path -LiteralPath $Item.Path) {
        Remove-ItemProperty -LiteralPath $Item.Path -Name $Item.Name -ErrorAction SilentlyContinue
    }
}

function Restore-LegacyState {
    param(
        [Parameter(Mandatory)][string]$StateFile,
        [switch]$Quiet
    )

    if (-not (Test-Path -LiteralPath $StateFile -PathType Leaf)) {
        throw "Restore state not found: $StateFile"
    }

    $state = Import-Clixml -LiteralPath $StateFile
    if ($state.SchemaVersion -ne 1) {
        throw "Unsupported restore-state schema: $($state.SchemaVersion)"
    }
    if ($state.ComputerName -ne $env:COMPUTERNAME) {
        throw "This state belongs to computer '$($state.ComputerName)', not '$env:COMPUTERNAME'."
    }

    foreach ($item in $state.Registry) {
        Restore-RegistryState -Item $item
    }

    foreach ($item in $state.Tasks) {
        if (-not $item.Exists) { continue }
        $task = Get-TaskOrNull -Path $item.Path -Name $item.Name
        if ($null -eq $task) {
            Write-Warning "Cannot restore missing task: $($item.Path)$($item.Name)"
            continue
        }
        if ($item.Enabled) {
            Enable-ScheduledTask -InputObject $task | Out-Null
        }
        else {
            Disable-ScheduledTask -InputObject $task | Out-Null
        }
    }

    foreach ($item in $state.Services) {
        if (-not $item.Exists) { continue }
        $service = Get-Service -Name $item.Name -ErrorAction SilentlyContinue
        if ($null -eq $service) {
            Write-Warning "Cannot restore missing service: $($item.Name)"
            continue
        }

        Set-Service -Name $item.Name -StartupType $item.StartupType
        Restore-RegistryState -Item $item.DelayedAutoState

        if ($item.Status -eq 'Running') {
            Start-Service -Name $item.Name -ErrorAction Continue
        }
        else {
            Stop-Service -Name $item.Name -ErrorAction Continue
        }
    }

    if (-not $Quiet) {
        Write-Host "Restored state from: $StateFile" -ForegroundColor Green
        Write-Host 'Reboot Windows to complete restoration.' -ForegroundColor Yellow
    }
}

function Restore-State {
    param([Parameter(Mandatory)][string]$StateFile)
    if (-not (Test-Path -LiteralPath $StateFile -PathType Leaf)) { throw "Backup not found: $StateFile" }
    $state = Import-Clixml -LiteralPath $StateFile
    if ($state.SchemaVersion -eq 2) { Restore-PostUpdateState -StateFile $StateFile; return }
    if ($state.SchemaVersion -eq 1) {
        Write-Warning 'Restoring a legacy v1 backup will replay all targets captured by that older script.'
        Restore-LegacyState -StateFile $StateFile
        return
    }
    throw "Unsupported backup schema $($state.SchemaVersion)."
}

function Show-Plan {
    Write-Section 'Dell G15 5530 - NUCLEAR feature / background debloat (preview)'

    $edition = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
    Write-Host "Script version : $ScriptVersion"
    Write-Host "Windows edition: $edition"
    Write-Host 'NVIDIA App     : all NVIDIA services left unchanged'
    Write-Warning 'NUCLEAR: may disable optional features including the entire Windows Search UI, Store-app background activity, sync, Widgets, recording, print/scan and location. Use Win+R or pinned apps for navigation.'
    if ($KeepOutlook) { Write-Host 'Preserving Outlook-related Office, indexing, sync and notification targets.' -ForegroundColor Cyan }
    if ($KeepLockScreen) { Write-Host 'Preserving lock-screen notification targets.' -ForegroundColor Cyan }
    Write-Host 'No forced reboot. Restart once after review of the Apply results.'

    Write-Host ''
    Write-Host 'Services:' -ForegroundColor Cyan
    foreach ($target in $ProtectedServiceNotes) {
        $service = Get-Service -Name $target.Name -ErrorAction SilentlyContinue
        if ($null -eq $service) {
            Write-Host "  [not installed] $($target.Name)"
            continue
        }
        $startup = Get-ServiceStartupType -Name $target.Name
        Write-Host ('  {0}: {1}/{2} -> UNCHANGED (protected)' -f $target.Name, $startup, $service.Status)
        Write-Host ('    {0}' -f $target.Reason) -ForegroundColor Yellow
    }
    foreach ($target in @(Get-RunServiceTargets)) {
        $service = Get-Service -Name $target.Name -ErrorAction SilentlyContinue
        if ($null -eq $service) {
            Write-Host "  [not installed] $($target.Name)"
            continue
        }
        $startup = Get-ServiceStartupType -Name $target.Name
        if ($target.Name -eq 'ClickToRunSvc') {
            $next = if ($startup -eq $target.StartupType) { 'ALREADY CONFIGURED (startup only)' } else { 'Manual (current running state preserved)' }
            Write-Host ('  {0}: {1}/{2} -> {3}' -f $target.Name, $startup, $service.Status, $next)
            Write-Host ('    {0}' -f $target.Reason) -ForegroundColor DarkGray
            continue
        }
        if ($startup -eq $target.StartupType -and $service.Status -eq 'Stopped') {
            Write-Host ('  {0}: {1}/{2} -> ALREADY CONFIGURED' -f $target.Name, $startup, $service.Status)
        }
        else {
            Write-Host ('  {0}: {1}/{2} -> {3}/Stopped' -f $target.Name, $startup, $service.Status, $target.StartupType)
        }
        Write-Host ('    {0}' -f $target.Reason) -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host 'Scheduled tasks:' -ForegroundColor Cyan
    foreach ($target in @(Get-RunTaskTargets)) {
        $task = Get-TaskOrNull -Path $target.Path -Name $target.Name
        if ($null -eq $task) {
            Write-Host "  [not installed] $($target.Path)$($target.Name)"
            continue
        }
        Write-Host ('  {0}{1}: Enabled={2} -> False' -f $target.Path, $target.Name, $task.Settings.Enabled)
        Write-Host ('    {0}' -f $target.Reason) -ForegroundColor DarkGray
    }
    foreach ($target in $ProtectedTaskNotes) {
        $task = Get-TaskOrNull -Path $target.Path -Name $target.Name
        if ($null -eq $task) {
            Write-Host "  [not installed] $($target.Path)$($target.Name)"
            continue
        }
        Write-Host ('  {0}{1}: Enabled={2} -> UNCHANGED (report-only)' -f $target.Path, $target.Name, $task.Settings.Enabled)
        Write-Host ('    {0}' -f $target.Reason) -ForegroundColor Yellow
    }

    Write-Host ''
    Write-Host 'Documented policies:' -ForegroundColor Cyan
    $applicable = @(Get-ApplicableRegistryTargets)
    foreach ($target in $applicable) {
        $old = Get-RegistryValueState -Path $target.Path -Name $target.Name
        $oldText = if ($old.ValueExists) { [string]$old.Value } else { '<not configured>' }
        Write-Host ('  {0}\{1}: {2} -> {3}' -f $target.Path, $target.Name, $oldText, $target.Value)
        Write-Host ('    {0}' -f $target.Reason) -ForegroundColor DarkGray
    }

    foreach ($target in $RegistryTargets) {
        if (Test-PreservedRegistryTarget $target) {
            Write-Host "  [preserved; unchanged] $($target.Path)\$($target.Name)"
            continue
        }
        if (@($applicable | Where-Object { $_.Path -eq $target.Path -and $_.Name -eq $target.Name }).Count -eq 0) {
            Write-Host "  [not applicable: edition/build/template; unchanged] $($target.Path)\$($target.Name)"
        }
    }
    $aiPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'
    foreach ($name in $ReportedAIValues) {
        $old = Get-RegistryValueState -Path $aiPath -Name $name
        $oldText = if ($old.ValueExists) { [string]$old.Value } else { '<not configured>' }
        Write-Host "  [report only] $name = $oldText"
    }

    Write-Host ''
    Write-Host 'Changes needed now (exact apply plan):' -ForegroundColor Cyan
    $planned = @(Get-PostUpdatePlan)
    Write-Host ("  {0} change(s); {1} services, {2} tasks, {3} registry values." -f $planned.Count,
        @($planned | Where-Object Kind -eq 'Service').Count,
        @($planned | Where-Object Kind -eq 'Task').Count,
        @($planned | Where-Object Kind -eq 'Registry').Count)
    foreach ($entry in $planned) { Write-Host ("  {0}: {1} -> {2}" -f $entry.Kind,$entry.Name,$entry.Desired) }
    Write-Host '  Missing targets are skipped. Four exact protected tasks get a temporary SYSTEM retry only on Access Denied.'
    Write-Host '  SYSTEM helper uses only schtasks.exe on demand, verifies state and unregisters itself; no ownership/ACL changes or TrustedInstaller fallback.'
    Write-Host '  Successful changes are retained if another target fails. Only that failed target is rolled back.'
    Write-Host '  RestoreLatest/RestoreFrom intentionally undo debloating; use only when you want to revert.'
    Write-Host '  Disabling services removes their background activity; installed components remain available for rollback.'
    Write-Host '  This is a configured-target check, not a network-level proof of zero telemetry.'
    Write-Host ''
    Write-Host 'Deliberately preserved:' -ForegroundColor Cyan
    Write-Host '  Defender, Firewall, Windows Update, Edge/Office update tasks'
    Write-Host '  Intel Innovation Platform Framework, Intel audio/HDCP, Wi-Fi services'
    Write-Host '  NVIDIA App services, display driver and Control Panel container'
    Write-Host '  Dell thermal/power components, Realtek/Dolby audio, Bluetooth and USB'
    Write-Host '  Hyper-V, WSL, Host Network Service and virtualization networking'
    Write-Host '  Dec 18 additions: NVIDIA auto-update tasks disabled; use manual driver/App updates.'
    if (!$KeepOutlook) { Write-Host '  Office Click-to-Run startup becomes Manual; keep Office updated and test launching Office.' }
    Write-Host '  Only the audited Realtek Run value is removed; driver and service retained. Test audio jack/console.'
    Write-Host '  Search and Resume may be suppressed by policy/configuration; their binaries and the WebView2 runtime remain installed.'
    Write-Host '  TextInputHost, touch/keyboard input, Start/Explorer, WinGet/App Installer, sign-in'
    Write-Host '  Sleep, hibernation, Task Scheduler, GPU-Undervolt-Startup, drivers and Appx packages'
    Write-Host '  Recall snapshot-related policy settings are not changed; Recall policy enforcement remains enabled.'

}

function Invoke-Apply {
    Assert-Administrator
    Show-Plan

    $plan = @(Get-PostUpdatePlan)
    Write-Section 'Applying'
    Write-Host "Planned changes: $($plan.Count)"
    foreach ($entry in $plan) { Write-Host ("  {0}: {1} -> {2}" -f $entry.Kind, $entry.Name, $entry.Desired) }
    if ($plan.Count -eq 0) {
        if ($script:PlanIssues.Count) { throw ($script:PlanIssues -join [Environment]::NewLine) }
        Write-Host 'Already configured; no backup needed.'
        return
    }
    $id = (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
    $directory = Join-Path $StateRoot $id
    New-Item -Path $directory -ItemType Directory -Force | Out-Null
    $stateFile = Join-Path $directory 'state.xml'
    $state = [pscustomobject]@{
        SchemaVersion=2; ScriptVersion=$ScriptVersion; Id=$id
        CreatedUtc=[DateTime]::UtcNow.ToString('o')
        ComputerName=$env:COMPUTERNAME; UserSid=(Get-CurrentUserSid); Entries=$plan
        Attempted=@(); Restored=$false; Result='Prepared'; Failures=@($script:PlanIssues)
    }
    Save-PostUpdateState -State $state -File $stateFile
    Write-Host "Backup: $stateFile"
    for ($i=0; $i -lt $plan.Count; $i++) {
        # Validate BEFORE journaling: a stale plan must not restore over newer settings.
        try { Assert-EntryUnchanged -Entry $plan[$i] }
        catch {
            $message = "$($plan[$i].Name): $($_.Exception.Message)"
            $state.Failures += $message
            Write-Warning $message
            Save-PostUpdateState -State $state -File $stateFile
            continue
        }
        $state.Attempted = @($state.Attempted) + $i
        $state.Result = 'Applying'
        # If journal persistence fails, abort BEFORE touching the target.
        Save-PostUpdateState -State $state -File $stateFile
        try { Invoke-PostUpdateEntry -Entry $plan[$i] }
        catch {
            $message = "$($plan[$i].Name): $($_.Exception.Message)"
            try {
                # Never undo unrelated successful debloating because one target failed.
                Restore-PostUpdateEntry -Entry $plan[$i]
                $state.Attempted = @($state.Attempted | Where-Object { $_ -ne $i })
                $message += ' Only this target was restored.'
            }
            catch { $message += " Target rollback incomplete: $($_.Exception.Message)" }
            $state.Failures += $message
            Write-Warning $message
        }
        Save-PostUpdateState -State $state -File $stateFile
    }
    $state.Result = if ($state.Failures.Count) { 'AppliedWithFailures' } else { 'Applied' }
    Save-PostUpdateState -State $state -File $stateFile
    if ($state.Failures.Count) {
        throw ("Completed with failures; successful changes retained. Backup: $stateFile`n" + ($state.Failures -join "`n"))
    }
    Write-Host 'Applied and verified.' -ForegroundColor Green
    Write-Host "Restore state: $stateFile"
    Write-Host 'Restart once before measuring idle power.' -ForegroundColor Yellow
}
function Invoke-Diagnose {
    Assert-Administrator
    Write-Section 'G15 debloat diagnosis (one-shot; no resident polling)'

    Write-Host 'Target services:' -ForegroundColor Cyan
    foreach ($target in $ServiceTargets) {
        $service = Get-Service -Name $target.Name -ErrorAction SilentlyContinue
        if ($null -eq $service) {
            Write-Host "  $($target.Name): not installed"
        }
        else {
            Write-Host ('  {0}: Startup={1}; Status={2}' -f $target.Name, (Get-ServiceStartupType $target.Name), $service.Status)
        }
    }

    # Always report both NVIDIA containers so it is obvious that the display
    # container was intentionally retained.
    foreach ($name in @('NVDisplay.ContainerLocalSystem', 'NvContainerLocalSystem')) {
        if ($ServiceTargets.Name -contains $name) { continue }
        $service = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($null -ne $service) {
            Write-Host ('  {0}: Startup={1}; Status={2}' -f $name, (Get-ServiceStartupType $name), $service.Status)
        }
    }

    Write-Host ''
    Write-Host 'Relevant running processes:' -ForegroundColor Cyan
    $names = @('IntelGraphicsSoftware', 'IntelGraphicsSoftware.Service', 'PresentMonService', 'CrossDeviceResume', 'msedgewebview2', 'SearchHost', 'SearchIndexer', 'TextInputHost', 'WindowsPackageManagerServer', 'RtkAudUService64', 'Intel_PIE_Service', 'Widgets', 'WidgetService', 'GameBar', 'MSIAfterburner')
    $processes = Get-Process -Name $names -ErrorAction SilentlyContinue |
        Sort-Object ProcessName, Id |
        Select-Object ProcessName, Id,
            @{Name = 'CPUSeconds'; Expression = { if ($null -eq $_.CPU) { $null } else { [math]::Round($_.CPU, 2) } } },
            @{Name = 'MemoryMB'; Expression = { [math]::Round($_.WorkingSet64 / 1MB, 1) } }
    if ($null -eq $processes) {
        Write-Host '  None of the tracked optional processes are running.'
    }
    else {
        $processes | Format-Table -AutoSize
    }

    Write-Host 'WebView2 and optional process parent chain (snapshot; no GPU polling):' -ForegroundColor Cyan
    $allProcesses = @(Get-CimInstance Win32_Process)
    $byPid = @{}
    foreach ($p in $allProcesses) { $byPid[[int]$p.ProcessId] = $p }
    foreach ($p in @($allProcesses | Where-Object { $_.Name -in @('msedgewebview2.exe','CrossDeviceResume.exe','SearchHost.exe','RtkAudUService64.exe','Intel_PIE_Service.exe') })) {
        $parent = $byPid[[int]$p.ParentProcessId]
        $parentName = if ($null -ne $parent) { $parent.Name } else { '<exited or unavailable>' }
        Write-Host ('  {0} PID {1} <- {2} PID {3}' -f $p.Name,$p.ProcessId,$parentName,$p.ParentProcessId)
    }
    Write-Host ''
    Write-Host 'NUCLEAR task status (read-only):' -ForegroundColor Cyan
    Clear-TaskCache
    foreach ($target in @($RetryProtectedTasks) + @($TaskTargets | Where-Object {
        $_.Path -like '\Microsoft\Windows\WindowsAI\*' -and $_.Name -notin $RetryProtectedTasks.Name
    }) + @($ProtectedTaskNotes | Where-Object Name -eq 'PolicyConfiguration')) {
        $task = Get-TaskOrNull -Path $target.Path -Name $target.Name
        if ($null -ne $task) {
            Write-Host ('  {0}{1}: Enabled={2}; State={3}' -f $target.Path,$target.Name,$task.Settings.Enabled,$task.State)
        } else { Write-Host ('  {0}{1}: not installed' -f $target.Path,$target.Name) }
    }
    Write-Host 'NUCLEAR policy / template status (read-only):' -ForegroundColor Cyan
    foreach ($target in @(Get-ApplicableRegistryTargets | Where-Object {
        $_.Name -in @('DisableSearch','LetAppsRunInBackground','AllowNewsAndInterests','IsResumeAllowed','EnableCdp','EnableMmx','DisableClickToDo','DisableSettingsAgent','BackgroundModeEnabled','StartupBoostEnabled','RtkAudUService','Start')
    })) {
        $actual = Get-RegistryValueState -Path $target.Path -Name $target.Name
        $value = if ($actual.ValueExists) { [string]$actual.Value } else { '<not present>' }
        Write-Host ('  {0}\{1}: {2}' -f $target.Path,$target.Name,$value)
    }
    Write-Host 'Temporary SYSTEM helper task check (read-only):' -ForegroundColor Cyan
    $helpers = @(Get-ScheduledTask -TaskPath '\' -ErrorAction Stop | Where-Object { $_.TaskName -like 'G15-Debloat-System-*' })
    if ($helpers.Count -eq 0) { Write-Host '  No temporary SYSTEM helpers found.' -ForegroundColor Green }
    else { $helpers | Select-Object TaskName,State | Format-Table -AutoSize; Write-Warning 'Review any remaining exact helper task after a previous interrupted run.' }
    Write-Host 'Undervolt startup task (read-only):' -ForegroundColor Cyan
    $uv = Get-ScheduledTask -TaskName 'GPU-Undervolt-Startup' -TaskPath '\' -ErrorAction SilentlyContinue
    if ($null -ne $uv) {
        Get-ScheduledTaskInfo -InputObject $uv | Select-Object LastRunTime, LastTaskResult, NumberOfMissedRuns | Format-List
    } else { Write-Warning 'GPU-Undervolt-Startup not found; this debloat does not create or alter it.' }
    Write-Host 'Power requests:' -ForegroundColor Cyan
    & powercfg.exe /requests

    Write-Host ''
    Write-Host 'Wake timers:' -ForegroundColor Cyan
    & powercfg.exe /waketimers

    Write-Host ''
    Write-Host ''
    Write-Host 'This diagnosis does not call nvidia-smi and does not poll the GPU.' -ForegroundColor DarkGray
}


# ============================================================================
# ADD-ONLY APPENDIX (2026-11-05): user-approved background-service cleanup.
# All lines of the original G15-Precision-Debloat(7).ps1 are preserved verbatim.
# Added before the existing entry point so -Preview, -Apply, -Diagnose,
# -RestoreLatest and -RestoreFrom use the ORIGINAL journal/rollback engine.
# The original NVIDIA-related configuration and reporting is untouched.
# The original Office background task targets are already present (no repeats).
# The original protected WindowsAI / UsageAndQualityInsights tasks remain
# report-only; this appendix does not bypass task-protection mechanisms.
# Intel HDCP (cplspcon) and Office Click-to-Run are NOT added or modified.
# ============================================================================

# NoImaging: disable Windows Image Acquisition for scanner/image-import workflows.
$appendWia = [pscustomobject]@{
    Name = 'StiSvc'
    StartupType = 'Disabled'
    Reason = 'Optional Windows Image Acquisition: scanning and some camera import will be unavailable.'
}
$AllServiceTargets += $appendWia
$ServiceTargets += $appendWia

# QuietTasks, except NVIDIA: only the non-protected speech download task
# not already covered by the original script. Office tasks are already covered.
$TaskTargets += [pscustomobject]@{
    Path = '\Microsoft\Windows\Speech\'
    Name = 'SpeechModelDownloadTask'
    Reason = 'Suppress automatic Windows speech-model downloads; on-demand speech features may need manual repair.'
}

# NoNotifications: block toast notification UI and disable per-user WNS template.
# Existing WpnUserService_<suffix> instances may continue until sign-out/reboot.
# Security prompts, UAC, alarms and app-native alerts can still appear.
$RegistryTargets += @(
    [pscustomobject]@{
        Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications'
        Name='ToastEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0
        Reason='Suppress toast notifications for the current Windows account.'
    },
    [pscustomobject]@{
        Path='HKCU:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications'
        Name='NoToastApplicationNotification'; Type='DWord'; Value=1; Editions='All'; MinBuild=0
        Reason='Turn off Windows app toast notifications by user policy.'
    },
    [pscustomobject]@{
        Path='HKLM:\SYSTEM\CurrentControlSet\Services\WpnUserService'
        Name='Start'; Type='DWord'; Value=4; Editions='All'; MinBuild=0
        Reason='Disable Windows per-user push-notification service template; sign out or reboot.'
    }
)

# END ADD-ONLY APPENDIX

# ============================================================================
# AUDIT-BASED ADDITIONS v1.4.0-audit - 2026-11-11
# Source ZIP: 20261111-035420-867-570843c6.zip, captured 2026-11-11 03:54 UTC.
# All original script lines and targets are retained. This appendix adds ONLY
# 3 services, 7 tasks and 1 registry value in response to the findings below.
# CSV row references count the header as row 1.
# No Appx/Win32 uninstall: the ZIP contains no installed-application inventory.
# No generic Edge, advertising, Game DVR, Widgets or background-app tweaks.
# No deletion of user files, app data, Windows components or driver files.
# All added changes use the existing schema-2 backup/verification/restore engine.
#
# Evidence and consequences:
# - Services.csv rows 236/237/249: three print/scan helpers are Manual/Stopped.
#   Spooler and PrintNotify are Disabled/Stopped (rows 91/92); StiSvc is still
#   Auto/Running (row 46), already targeted by the ORIGINAL appendix. Add the
#   related helpers to prevent their on-demand activation under this no-print /
#   no-scan configuration. No claim of a current CPU saving from stopped services.
# - Scheduled-Tasks.csv rows 194/195: both Printing tasks are enabled despite
#   Spooler being disabled. Disable optional printer provisioning/cleanup tasks.
# - Scheduled-Tasks.csv rows 215/216: both account-picture update tasks enabled.
#   Disable automatic account-picture refresh; existing picture is not deleted.
# - Scheduled-Tasks.csv row 228 / Details: PowerGridForecastTask enabled and ran
#   successfully at 03:39:50 on audit day. Disable this optional forecast refresh;
#   grid-carbon-aware scheduling may lose fresh forecasts. Local power plans,
#   Windows Update installation and its security update tasks remain untouched.
# - Services.csv row 114: SysMain Disabled/Stopped, while Scheduled-Tasks.csv
#   rows 232/233 show its resource-priority sync and working-set swap assessment
#   tasks enabled. Disable these remaining tasks in line with existing choice;
#   their assessment/optimization work will no longer run. No pagefile changes.
# - Services.csv row 5: cbdhsvc_10bb7c Auto/Running. Disable the stable cbdhsvc
#   per-user service TEMPLATE (Start=4), not the audit's session-specific suffix.
#   Win+V clipboard history/cloud clipboard features become unavailable. Normal
#   copy/paste is expected to remain; verify after reboot in your normal apps.
#   Existing instances may remain alive until sign-out/reboot. Prior Start value
#   is journaled; restore then sign out/reboot to recreate enabled instances.
#   Microsoft reference for template disabling:
#   https://learn.microsoft.com/windows/application-management/per-user-services-in-windows
#
# Findings deliberately left without a new mutation:
# - CrossDeviceResume PID 5648 (Running-Processes.csv row 69), 63.1 MB, sampled
#   CPU delta=0: observed, but its Resume preference is NOT in Policies.csv.
#   No speculative policy or protected SystemApps executable removal is added.
# - SearchHost -> WebView2 parent chain (Process-Paths.csv): WebView2 presence
#   does not establish that Edge browser background mode or Widgets is enabled.
# - Startup-Programs.csv contains only Realtek audio and SecurityHealth entries.
# - Power-Requests.txt and Power-WakeTimers.txt show no active blockers/timers.
# - CPU sample is 15 seconds, not a battery/energy benchmark. No promised gains.
# ============================================================================

$ScriptVersion = '1.4.0-audit'

$AuditServiceAdditions = @(
    [pscustomobject]@{
        Name='PrintDeviceConfigurationService'; StartupType='Disabled'
        Reason='Audit Services.csv row 236: Manual/Stopped printer configuration helper; Spooler already Disabled (row 91). Prevent on-demand printer configuration under existing no-print setup.'
    },
    [pscustomobject]@{
        Name='PrintScanBrokerService'; StartupType='Disabled'
        Reason='Audit Services.csv row 237: Manual/Stopped print/scan broker; printing already disabled and original script targets WIA. Print/scan brokering becomes unavailable.'
    },
    [pscustomobject]@{
        Name='WiaRpc'; StartupType='Disabled'
        Reason='Audit Services.csv row 249: Manual/Stopped still-image acquisition events helper; original script already disables StiSvc. Scanner/import event support becomes unavailable.'
    }
)
$AllServiceTargets += $AuditServiceAdditions
$ServiceTargets += $AuditServiceAdditions

$TaskTargets += @(
    [pscustomobject]@{
        Path='\Microsoft\Windows\Printing\'; Name='EduPrintProv'
        Reason='Audit Scheduled-Tasks.csv row 194: enabled printer provisioning task despite disabled Spooler. Disable automatic education printer provisioning.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\Printing\'; Name='PrinterCleanupTask'
        Reason='Audit Scheduled-Tasks.csv row 195: enabled printer cleanup task despite disabled Spooler. Automatic printer cleanup will no longer run.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\Shell\'; Name='UpdateUserPictureTask'
        Reason='Audit Scheduled-Tasks.csv row 215: enabled optional account-picture refresh task. Automatic account-picture refresh unavailable; existing picture retained.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\Shell\'; Name='UpdateUserPictureTaskContained'
        Reason='Audit Scheduled-Tasks.csv row 216: enabled contained account-picture refresh task. Automatic account-picture refresh unavailable; existing picture retained.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\Sustainability\'; Name='PowerGridForecastTask'
        Reason='Audit Scheduled-Tasks.csv row 228: enabled, last successful run 03:39:50 on audit day. Stop optional grid-forecast refresh; carbon-aware scheduling may lose current forecast data.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\Sysmain\'; Name='ResPriStaticDbSync'
        Reason='Audit Scheduled-Tasks.csv row 232: enabled resource-priority database sync while SysMain is already disabled (Services.csv row 114). This optional optimization/sync task will no longer run.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\Sysmain\'; Name='WsSwapAssessmentTask'
        Reason='Audit Scheduled-Tasks.csv row 233: enabled working-set swap assessment while SysMain is already disabled. Stop this assessment; pagefile and memory-management settings unchanged.'
    }
)

$RegistryTargets += [pscustomobject]@{
    Path='HKLM:\SYSTEM\CurrentControlSet\Services\cbdhsvc'
    Name='Start'; Type='DWord'; Value=4; Editions='All'; MinBuild=0
    Reason='Audit Services.csv row 5: clipboard user service cbdhsvc_10bb7c Auto/Running. Disable its template; sign out/reboot. Win+V history/cloud clipboard unavailable; verify normal copy/paste in your apps.'
}

# END AUDIT-BASED ADDITIONS

# ============================================================================
# AUDIT-BASED ADDITIONS v1.4.1-audit - 2026-11-13
# Source: 20261113-065652-455-131f647f.zip, captured 06:56:52 UTC.
# Every line and target from G15-Precision-Debloat(10).ps1 is preserved.
# Only TWO scheduled-task targets are added; no service or registry additions.
#
# Evidence (CSV header is row 1):
# - Services.csv row 128: PushToInstall is Disabled/Stopped, matching the
#   existing script's service target. This service is not re-enabled here.
# - Scheduled-Tasks.csv rows 197/198: LoginCheck and Registration are enabled.
#   Both were disabled in the 2026-11-11 audit, and are now enabled again.
# - Scheduled-Tasks-Details.csv rows 197/198: each calls sc.exe to start
#   pushtoinstall with its login/registration argument. Last runs were
#   05:39:29 and 06:49:18 on 2026-11-13, each with LastTaskResult=1058.
#   Disable these launch attempts in line with existing remote-install opt-out.
#   Remote Microsoft Store push-install checks/registration will not run;
#   ordinary local Store/App Installer update tasks are unchanged.
#
# Review findings requiring NO additional target:
# - StiSvc is still Auto/Running; three prior print/scan helper targets remain
#   Manual/Stopped. Seven tasks added in v1.4.0 are still enabled. All are
#   already handled by existing targets; no duplicates or forced ACL bypass.
# - Clipboard user service cbdhsvc_1118ea is Auto/Running. Its stable template
#   is already targeted; do not hard-code the new session-specific suffix.
#   Policies.csv does not capture template Start, so it cannot establish
#   whether that template setting has been applied. Sign out/reboot to verify.
# - No optional startup additions: still only Realtek audio and SecurityHealth.
# - No active power requests/wake timers. No power-plan changes justified.
# - No app inventory in this ZIP, so no app uninstall targets are introduced.
# - A newly listed PlutonQcService is not grounds for disabling hardware/
#   security services. Protected and core Windows components remain unchanged.
#
# The existing per-target journal, verification, independent rollback and
# RestoreLatest/RestoreFrom logic handles these exact additional task pairs.
# ============================================================================

$ScriptVersion = '1.4.1-audit'
$TaskTargets += @(
    [pscustomobject]@{
        Path='\Microsoft\Windows\PushToInstall\'
        Name='LoginCheck'
        Reason='2026-11-13 audit Scheduled-Tasks.csv row 197: enabled; sc.exe start pushtoinstall login last returned 1058 at 05:39:29. Service already Disabled/Stopped (Services.csv row 128); stop this remote-install service launch attempt.'
    },
    [pscustomobject]@{
        Path='\Microsoft\Windows\PushToInstall\'
        Name='Registration'
        Reason='2026-11-13 audit Scheduled-Tasks.csv row 198: enabled; sc.exe start pushtoinstall registration last returned 1058 at 06:49:18. Service already Disabled/Stopped (Services.csv row 128); stop this remote-install registration launch attempt.'
    }
)

# END 2026-11-13 AUDIT ADDITIONS


# ============================================================================
# v1.4.2-audit: user-reported Access denied on 2026-11-13 Apply.
# UpdateUserPictureTask and UpdateUserPictureTaskContained failed independently;
# that run retained all other successful debloating. They are now report-only,
# with no further disabling attempts. All other targets/settings are preserved.
# Keep exact legacy pairs for validation of prior schema-2 backup journals.
# This does not bypass permissions or hide failures on unrelated targets.
# ============================================================================
$ScriptVersion = '1.4.2-audit'
$LegacyRestoreTaskTargets = @($TaskTargets | Where-Object {
    $_.Path -eq '\Microsoft\Windows\Shell\' -and
    $_.Name -in @('UpdateUserPictureTask', 'UpdateUserPictureTaskContained')
})
$TaskTargets = @($TaskTargets | Where-Object {
    -not ($_.Path -eq '\Microsoft\Windows\Shell\' -and
        $_.Name -in @('UpdateUserPictureTask', 'UpdateUserPictureTaskContained'))
})
foreach ($target in $LegacyRestoreTaskTargets) {
    $ProtectedTaskNotes += [pscustomobject]@{
        Path=$target.Path; Name=$target.Name
        Reason='Access denied during the 2026-11-13 Apply run. Account-picture task left unchanged; report only, no disable attempt.'
    }
}
# END v1.4.2-audit


# ============================================================================
# AUDIT-BASED ADDITIONS v1.4.3-audit - 2026-12-18
# Source: 20261218-020533-619-52a10c18.zip, captured 02:05 UTC.
# Every original line and existing target is preserved. The small new engine
# branches above are exclusive to the new Office and Realtek operations.
# No additional service, task, registry target, or unrelated policy changed.
#
# Resume: use the current-account preference, not destructive SystemApps
# removal or unsupported PolicyManager edits. The Settings toggle is documented
# at https://support.microsoft.com/en-us/windows/apps/phonelink/cross-device-resume-feature
# The registry mapping is independently reported at
# https://www.elevenforum.com/t/enable-or-disable-resume-app-from-device-and-continue-on-windows-11-pc.29671/
# The process may still launch; do not claim 61 MB of guaranteed savings.
#
# SearchHost spawned the six WebView2 processes. Disable web suggestions only;
# no SearchHost, WebView2, SearchIndexer, WSearch or indexing state mutation.
# Windows 11 Home/Pro registry workaround is reported at
# https://www.windowscentral.com/microsoft/windows-11/how-to-stop-internet-results-in-search-for-windows-11
# This is the same intended web-suggestion opt-out as the reviewed O&O choice;
# Microsoft documents the policy's File Explorer suggestion behavior separately.
# It may not prevent WebView2 from starting; retain its security updates.
#
# Office: user explicitly approved Manual (not Disabled) on 2026-12-18.
# Do not stop an active ClickToRunSvc; existing Office update tasks remain.
# Check that Office starts and updates properly after reboot; revert if not.
#
# Realtek: user explicitly approved disabling only startup entry RtkAudUService.
# Journal exact prior value/type; remove that single Run value, and restore it
# on rollback. Validate the audited Realtek background command before removal.
# No audio service, driver, scheduled task, process killing or ACL edits.
# Jack detection, audio enhancements or audio-console behavior may change.
#
# NVIDIA: exact root task names from current audit. NVIDIA services, drivers and
# GPU settings stay unchanged. New GUIDs after reinstall are not auto-targeted.
# The user must check for driver and app security updates manually.
# All new changes run through existing preview, schema-2 journaling, verified
# apply, independent rollback and RestoreLatest/RestoreFrom. No resident watcher.
# ============================================================================
$ScriptVersion = '1.4.3-audit'

$DecemberOfficeService = [pscustomobject]@{
    Name='ClickToRunSvc'; StartupType='Manual'
    Reason='User-approved manual Office Click-to-Run startup; preserve current running state. Office may start it on demand; verify launch and updates.'
}
$AllServiceTargets += $DecemberOfficeService
$ServiceTargets += $DecemberOfficeService

$TaskTargets += @(
    [pscustomobject]@{ Path='\'; Name='NvDriverUpdateCheckDaily_{B2FE1952-0186-46C3-BAEC-A80AA35AC5B8}'; Reason='Disable scheduled NVIDIA driver update checks; keep manual driver updates and security fixes current.' },
    [pscustomobject]@{ Path='\'; Name='NVIDIA App SelfUpdate_{B2FE1952-0186-46C3-BAEC-A80AA35AC5B8}'; Reason='Disable scheduled NVIDIA App self-update; keep NVIDIA App updated manually.' }
)

$RegistryTargets += @(
    [pscustomobject]@{
        Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\CrossDeviceResume\Configuration'
        Name='IsResumeAllowed'; Type='DWord'; Value=0; Editions='All'; MinBuild=26100
        Reason='Disable the current user Resume preference. No file removal; process may still launch.'
    },
    [pscustomobject]@{
        Path='HKCU:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
        Name='DisableSearchBoxSuggestions'; Type='DWord'; Value=1; Editions='All'; MinBuild=22000
        Reason='Suppress Windows Search web suggestions using the reported Windows 11 registry workaround; File Explorer recent suggestions may also be lost. Keep Search/WebView2 installed.'
    },
    [pscustomobject]@{
        Path='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
        Name='RtkAudUService'; Type='Remove'; Value='REMOVE RUN VALUE'; Editions='All'; MinBuild=0
        Reason='Remove only the audited Realtek login startup command after validating it. Keep its audio service and driver. Verify jack detection and audio console after reboot.'
    }
)
# END 2026-12-18 AUDIT ADDITIONS


# ============================================================================
# NUCLEAR v2.0.0 base - 2026-12-19
# Extends v1.4.3-audit without discarding existing settings or schema-2 journals.
# The latest audit showed WSearch/DiagTrack/CDPSvc already disabled; the Search
# UI, resume host, Realtek drivers and some maintenance tasks were still present.
# These extra targets are intentionally feature-sacrificing, not proven watt saves.
#
# Microsoft references:
# https://learn.microsoft.com/windows/client-management/mdm/policy-csp-search#disablesearch
# https://learn.microsoft.com/windows/client-management/mdm/policy-csp-newsandinterests
# https://learn.microsoft.com/windows/client-management/mdm/policy-csp-privacy#letappsruninbackground
# https://learn.microsoft.com/windows/application-management/per-user-services-in-windows
# https://learn.microsoft.com/windows/client-management/mdm/policy-csp-windowsai
# https://learn.microsoft.com/deployedge/microsoft-edge-policies/backgroundmodeenabled
# https://learn.microsoft.com/deployedge/microsoft-edge-browser-policies/startupboostenabled
# https://chromeenterprise.google/policies/background-mode-enabled/
#
# Deliberate exclusions: PIEServiceNew is Intel PROSet/Wireless, not proven
# telemetry-only. Preserve it, Realtek Audio Universal Service and Intel IPF.
# SearchHost and WebView2 will not be renamed, deleted or forcibly blocked.
# TextInputHost, WindowsPackageManagerServer and shell components are retained.
# Do NOT disable security, updates, account sign-in or scheduled-task engine.
# ============================================================================

$ScriptVersion = '2.3.0-nuclear'

$NuclearServiceAdditions = @(
    [pscustomobject]@{ Name='WSearch'; StartupType='Disabled'; Reason='Disable indexing completely; Explorer file search may be much slower.' },
    [pscustomobject]@{ Name='SysMain'; StartupType='Disabled'; Reason='Disable optional prefetch/background application optimization; cold app launches can be slower.' },
    [pscustomobject]@{ Name='Spooler'; StartupType='Disabled'; Reason='Disable all printing, including virtual PDF printers.' },
    [pscustomobject]@{ Name='PrintNotify'; StartupType='Disabled'; Reason='Disable optional printer extensions and notifications.' },
    [pscustomobject]@{ Name='Fax'; StartupType='Disabled'; Reason='Disable fax service.' },
    [pscustomobject]@{ Name='XboxGipSvc'; StartupType='Disabled'; Reason='Disable Xbox accessory management; Xbox controller accessories/settings may fail.' },
    [pscustomobject]@{ Name='XblAuthManager'; StartupType='Disabled'; Reason='Disable Xbox Live authentication; Xbox/Game Pass sign-in may fail.' },
    [pscustomobject]@{ Name='XblGameSave'; StartupType='Disabled'; Reason='Disable Xbox cloud game saves.' },
    [pscustomobject]@{ Name='XboxNetApiSvc'; StartupType='Disabled'; Reason='Disable Xbox Live networking integration; Xbox multiplayer may fail.' },
    [pscustomobject]@{ Name='lfsvc'; StartupType='Disabled'; Reason='Disable geolocation; location-based apps, automatic timezone and Find My Device location may be affected.' },
    [pscustomobject]@{ Name='SSDPSRV'; StartupType='Disabled'; Reason='Disable SSDP discovery; DLNA and UPnP device discovery unavailable.' },
    [pscustomobject]@{ Name='upnphost'; StartupType='Disabled'; Reason='Disable UPnP hosting; device auto-discovery/hosting may fail.' },
    [pscustomobject]@{ Name='AJRouter'; StartupType='Disabled'; Reason='Disable AllJoyn device discovery/routing.' },
    [pscustomobject]@{ Name='WalletService'; StartupType='Disabled'; Reason='Disable wallet-related features.' },
    [pscustomobject]@{ Name='RemoteRegistry'; StartupType='Disabled'; Reason='Disable remote registry administration; local registry tools remain.' },
    [pscustomobject]@{ Name='PeerDistSvc'; StartupType='Disabled'; Reason='Disable BranchCache content caching; enterprise branch caching unavailable.' },
    [pscustomobject]@{ Name='SEMgrSvc'; StartupType='Disabled'; Reason='Disable optional NFC payment/secure-element features.' }
)
# Do not duplicate existing targets; older journals still match exact names.
foreach ($target in $NuclearServiceAdditions) {
    if ($AllServiceTargets.Name -notcontains $target.Name) {
        $AllServiceTargets += $target
        $ServiceTargets += $target
    }
}

# Attempt these exact previously protected tasks through Task Scheduler.
# v2.2.0 adds the allowlisted temporary SYSTEM fallback; no permission changes.
$RetryProtectedTasks = @(
    [pscustomobject]@{ Path='\Microsoft\Windows\UsageAndQualityInsights\'; Name='UsageAndQualityInsights-MaintenanceTask'; Reason='Stop optional usage/quality insights maintenance (admin first; temporary SYSTEM retry on Access Denied).' },
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\ClickToDo\'; Name='ModelCachingLimit'; Reason='Stop optional Click to Do model cache limit maintenance (admin first; temporary SYSTEM retry on Access Denied).' },
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\ClickToDo\'; Name='ModelCachingUpdate'; Reason='Stop optional Click to Do model cache updates (admin first; temporary SYSTEM retry on Access Denied).' }
)
$ProtectedTaskNotes = @($ProtectedTaskNotes | Where-Object {
    $note = $_
    @($RetryProtectedTasks | Where-Object { $_.Path -eq $note.Path -and $_.Name -eq $note.Name }).Count -eq 0
})
$TaskTargets += $RetryProtectedTasks
$TaskTargets += @(
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\ClickToDo\'; Name='ModelCachingIdle'; Reason='Prevent idle AI model caching if re-enabled by an update.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\Settings\'; Name='InitialConfiguration'; Reason='Disable optional Windows Settings AI initialization; natural-language AI settings search may be unavailable. Admin first, SYSTEM retry on Access Denied.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\UPnP\'; Name='UPnPHostConfig'; Reason='Prevent optional UPnP host setup; UPnP discovery unavailable.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Work Folders\'; Name='Work Folders Logon Synchronization'; Reason='Prevent enterprise Work Folders login synchronization.' },
    [pscustomobject]@{ Path='\Microsoft\Windows\Work Folders\'; Name='Work Folders Maintenance Work'; Reason='Disable enterprise Work Folders maintenance.' },
    [pscustomobject]@{ Path='\Microsoft\XblGameSave\'; Name='XblGameSaveTask'; Reason='Prevent Xbox Live game-save background task.' }
)
# Recall PolicyConfiguration intentionally retained: it applies existing opt-out.
$ProtectedTaskNotes += [pscustomobject]@{ Path='\Microsoft\Windows\WindowsAI\Recall\'; Name='PolicyConfiguration'; Reason='Keep Recall policy enforcement. Do not change existing snapshot-related opt-out.' }

# Stable per-user service templates: absent templates are skipped; current
# instances may remain until sign-out/reboot. Normal clipboard copy/paste,
# basic keyboard/IME, Bluetooth pairing and capture infrastructure stay intact.
$NuclearTemplates = @(
    [pscustomobject]@{ Name='CDPUserSvc'; Reason='Disable cross-device background platform and nearby/resume experiences.' },
    [pscustomobject]@{ Name='OneSyncSvc'; Reason='Disable background personal mail/calendar/contact synchronization.' },
    [pscustomobject]@{ Name='MessagingService'; Reason='Disable SMS messaging integration.' },
    [pscustomobject]@{ Name='PimIndexMaintenanceSvc'; Reason='Disable contacts index maintenance; contact search and related apps may fail.' },
    [pscustomobject]@{ Name='UnistoreSvc'; Reason='Disable personal-data store service; packaged mail/calendar/contact apps may fail.' },
    [pscustomobject]@{ Name='UserDataSvc'; Reason='Disable personal-data access service; packaged mail/calendar/contact apps may fail.' },
    [pscustomobject]@{ Name='BcastDVRUserService'; Reason='Disable Xbox Game Bar recording/broadcast user service.' },
    [pscustomobject]@{ Name='PrintWorkflowUserSvc'; Reason='Disable per-user printing workflow.' }
)
foreach ($template in $NuclearTemplates) {
    $RegistryTargets += [pscustomobject]@{
        Path=('HKLM:\SYSTEM\CurrentControlSet\Services\' + $template.Name)
        Name='Start'; Type='DWord'; Value=4; Editions='All'; MinBuild=0
        Reason=$template.Reason
    }
}
$RegistryTargets += @(
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name='DisableSearch'; Type='DWord'; Value=1; Editions='Business'; MinBuild=22621; Reason='Fully disable the Search UI (including Win+S and Start type-to-search). Does not remove system apps.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name='EnableDynamicContentInWSB'; Type='DWord'; Value=0; Editions='Business'; MinBuild=22621; Reason='Disable Search highlights/promotional content.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Dsh'; Name='AllowNewsAndInterests'; Type='DWord'; Value=0; Editions='Business'; MinBuild=22000; Reason='Disable Widgets and news/weather board.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'; Name='LetAppsRunInBackground'; Type='DWord'; Value=2; Editions='Business'; MinBuild=22000; Reason='Force-deny background execution as the default for Windows packaged apps. Notifications/sync may fail; explicit per-app policies can override it.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='EnableMmx'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable Phone-PC linking; linked phones may need re-pairing after rollback.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='AllowCrossDeviceClipboard'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable cloud clipboard synchronization.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'; Name='AllowClipboardHistory'; Type='DWord'; Value=0; Editions='Business'; MinBuild=0; Reason='Disable clipboard history, keep normal copy/paste.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='DisableClickToDo'; Type='DWord'; Value=1; Editions='Business'; MinBuild=26100; Reason='Suppress Click to Do; support depends on build/hardware.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'; Name='DisableSettingsAgent'; Type='DWord'; Value=1; Editions='Enterprise'; MinBuild=26100; Reason='Disable Settings AI agent where supported. Existing Pro/Home value is retained.' },
    [pscustomobject]@{ Path='HKCU:\System\GameConfigStore'; Name='GameDVR_Enabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=22000; Reason='Disable Game DVR recording for the current user.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'; Name='AppCaptureEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=22000; Reason='Disable background game capture for the current user.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='BackgroundModeEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Prevent Edge browser background mode; WebView2 runtime remains intact.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='StartupBoostEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Prevent Edge browser startup boost/preload.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Google\Chrome'; Name='BackgroundModeEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Prevent Chrome background mode after its last window is closed.' }
)

# Additional browser and optional shell consumer suppression; journaled normally.
$RegistryTargets += @(
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='HubsSidebarEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Disable Edge sidebar and its embedded experiences.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='EdgeShoppingAssistantEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Disable Edge shopping assistant.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='NewTabPageContentEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Disable Edge new-tab news and feed content.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Edge'; Name='PersonalizationReportingEnabled'; Type='DWord'; Value=0; Editions='All'; MinBuild=0; Reason='Disable Edge personalization reporting.' },
    [pscustomobject]@{ Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Chat'; Name='ChatIcon'; Type='DWord'; Value=3; Editions='Business'; MinBuild=22000; Reason='Disable legacy Windows Chat taskbar integration where supported.' },
    [pscustomobject]@{ Path='HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; Name='TurnOffWindowsCopilot'; Type='DWord'; Value=1; Editions='Business'; MinBuild=22000; Reason='Disable legacy Windows Copilot integration where supported; standalone Copilot app may remain.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='TaskbarDa'; Type='DWord'; Value=0; Editions='All'; MinBuild=22000; Reason='Hide Widgets taskbar entry; existing machine policy controls feature availability.' },
    [pscustomobject]@{ Path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name='TaskbarMn'; Type='DWord'; Value=0; Editions='All'; MinBuild=22000; Reason='Hide legacy Chat taskbar entry where supported.' }
)
# END NUCLEAR PROFILE

# Fail fast on duplicate exact targets (keeps restore-journal allowlists unambiguous).
foreach ($group in @($AllServiceTargets | Group-Object Name | Where-Object Count -gt 1)) {
    throw "Duplicate service target: $($group.Name)"
}
foreach ($group in @(@($TaskTargets) + @($LegacyRestoreTaskTargets) | Group-Object -Property { $_.Path + '|' + $_.Name } | Where-Object Count -gt 1)) {
    throw "Duplicate task/legacy target: $($group.Name)"
}
foreach ($group in @($RegistryTargets | Group-Object -Property { $_.Path + '|' + $_.Name } | Where-Object Count -gt 1)) {
    throw "Duplicate registry target: $($group.Name)"
}

try {
    if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit Windows PowerShell for the native registry and services.' }
    switch ($PSCmdlet.ParameterSetName) {
        'Apply' {
            Invoke-Apply
        }
        'Diagnose' {
            Invoke-Diagnose
        }
        'RestoreLatest' {
            Assert-Administrator
            if (-not (Test-Path -LiteralPath $StateRoot)) {
                throw "No backups exist under $StateRoot"
            }
            $latest = $null
            foreach ($file in @(Get-ChildItem -LiteralPath $StateRoot -Filter 'state.xml' -File -Recurse |
                Sort-Object LastWriteTimeUtc -Descending)) {
                $saved = Import-Clixml -LiteralPath $file.FullName
                if ($saved.SchemaVersion -eq 2 -and -not $saved.Restored -and @($saved.Attempted).Count -gt 0) {
                    $latest = $file
                    break
                }
            }
            if ($null -eq $latest) {
                throw "No unrestored journaled changes were found under $StateRoot; use -RestoreFrom with an exact older state.xml path if needed."
            }
            Restore-State -StateFile $latest.FullName
        }
        'RestoreFrom' {
            Assert-Administrator
            Restore-State -StateFile $RestoreFrom
        }
        default {
            Show-Plan
            Write-Host ''
            Write-Host 'PREVIEW ONLY. Nothing was changed.' -ForegroundColor Yellow
            Write-Host ('Apply with: & "{0}" -Apply' -f $PSCommandPath)
        }
    }
}
catch {
    Write-Error $_.Exception.Message
    exit 1
}
