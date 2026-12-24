#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [switch]$KeepOneDrive,
    [switch]$KeepBitLocker,
    [switch]$KeepOutlook,
    [switch]$KeepLockScreen
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Pinned release. scripts/start.ps1 and scripts/main.ps1 at this tag
# support -Config directly; no -Run or -Preset argument is needed.
$version = '26.12.13'
$config = Join-Path $PSScriptRoot 'CTT-NUCLEAR-v1.json'
if (!(Test-Path -LiteralPath $config -PathType Leaf)) { throw "Missing CTT configuration: $config" }
$work = Join-Path $env:TEMP ('G15-CTT-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    # Omit selected actions; never modify or undo the original nuclear preset.
    $omit = @()
    if ($KeepOneDrive) { $omit += 'WPFTweaksRemoveOneDrive' }
    if ($KeepBitLocker) { $omit += 'WPFTweaksDisableBitLocker' }
    if ($KeepOutlook) {
        $omit += @('WPFTweaksDisableSearchIndexing','WPFTweaksDisableBGapps')
    }
    if ($KeepOutlook -or $KeepLockScreen) { $omit += 'WPFTweaksDisableNotifications' }
    if ($KeepLockScreen) { $omit += 'WPFToggleDisableLockscreen' }
    if ($omit.Count) {
        $preset = ConvertFrom-Json -InputObject (Get-Content -LiteralPath $config -Raw)
        $preset = @($preset)
        foreach ($key in $omit) {
            if (@($preset | Where-Object { $_ -ceq $key }).Count -ne 1) {
                throw "Expected exactly one CTT preservation target: $key. Review the preset before running."
            }
        }
        $filtered = @($preset | Where-Object { $_ -cnotin $omit })
        $config = Join-Path $work 'Runtime-CTT.json'
        ConvertTo-Json -InputObject $filtered | Set-Content -LiteralPath $config -Encoding UTF8
        Write-Host ('CTT omitted: ' + ($omit -join ', '))
    }
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/ChrisTitusTech/winutil/releases/tags/$version" -Headers @{'User-Agent'='G15-Toolkit'}
    $asset = @($release.assets | Where-Object { $_.name -eq 'winutil.ps1' })
    $url = "https://github.com/ChrisTitusTech/winutil/releases/download/$version/winutil.ps1"
    if ($release.tag_name -ne $version -or $asset.Count -ne 1 -or $asset[0].browser_download_url -ne $url) {
        throw 'Unexpected WinUtil release asset.'
    }
    $digest = [string]$asset[0].digest
    if ($digest -notmatch '^sha256:([a-fA-F0-9]{64})$') { throw 'WinUtil release has no verifiable GitHub SHA-256 digest.' }
    $hash = $Matches[1]
    $script = Join-Path $work 'winutil.ps1'
    Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $script
    if ((Get-FileHash -LiteralPath $script -Algorithm SHA256).Hash -ne $hash) { throw 'WinUtil SHA-256 mismatch.' }

    & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $script -Config $config
    if ($LASTEXITCODE -ne 0) { throw "WinUtil failed (exit $LASTEXITCODE)." }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
