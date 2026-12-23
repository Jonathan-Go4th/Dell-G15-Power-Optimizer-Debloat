#requires -Version 5.1
#requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$version = '2026.12.09'
$base = "https://github.com/Raphire/Win11Debloat/releases/download/$version"
$work = Join-Path $env:TEMP ('G15-Raphire-' + [guid]::NewGuid().ToString('N'))
$logDir = Join-Path $env:LOCALAPPDATA ('G15-Toolkit\Logs\Raphire-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $work,$logDir -Force | Out-Null
try {
    $zip = Join-Path $work 'Win11Debloat.zip'
    $sums = Join-Path $work 'SHA256SUMS'
    Invoke-WebRequest -Uri "$base/SHA256SUMS" -UseBasicParsing -OutFile $sums
    $line = @(Get-Content -LiteralPath $sums | Where-Object { $_ -match '^[a-fA-F0-9]{64}\s+\*?Win11Debloat\.zip\s*$' })
    if ($line.Count -ne 1) { throw 'Could not verify the release checksum manifest.' }
    $hash = ($line[0] -split '\s+')[0]
    Invoke-WebRequest -Uri "$base/Win11Debloat.zip" -UseBasicParsing -OutFile $zip
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $hash) { throw 'Win11Debloat SHA-256 mismatch.' }
    Expand-Archive -LiteralPath $zip -DestinationPath $work
    $script = Join-Path $work "Win11Debloat-$version\Win11Debloat.ps1"
    if (!(Test-Path -LiteralPath $script -PathType Leaf)) { throw 'Unexpected Win11Debloat release layout.' }

    # Exactly the feature selections evidenced in Win11Debloat-NUCLEAR-FINAL.log.
    # Current user for preferences; explicit all-users scope for Paint only.
    # Keep upstream restore point and registry backup; defer Explorer restart.
    $options = @(
        '-CLI', '-Silent', '-Language', 'en-US', '-SkipExplorerRestart',
        '-LogPath', $logDir, '-CreateRestorePoint',
        '-RemoveApps', '-Apps', 'Microsoft.Paint', '-AppRemovalTarget', 'AllUsers',
        '-DisableEdgeAI', '-DisableStartRecommended', '-DisableRecall',
        '-DisableCopilot', '-DisableDesktopSpotlight', '-DisableChromeAI',
        '-DisableStartWebView2', '-DisableAISvcAutoStart', '-DisableTelemetry',
        '-DisableSuggestions', '-DisableDriverUpdates', '-DisableSettingsHome',
        '-DisableAnimations', '-DisableStoreSearchSuggestions', '-DisableStickyKeys'
    )
    & "$PSHOME\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File $script @options
    $code = $LASTEXITCODE
    $log = Join-Path $logDir 'Win11Debloat.log'
    Write-Host "Raphire log: $log"
    if ($code -ne 0) { throw "Win11Debloat failed (exit $code)." }
    if (!(Test-Path -LiteralPath $log -PathType Leaf)) { throw 'Win11Debloat did not produce its transcript.' }
    $result = Get-Content -LiteralPath $log -Raw
    if ($result -notmatch 'Script completed! Please check above for any errors\.') { throw 'Win11Debloat did not report CLI completion.' }
    # Upstream CLI may return zero despite feature/app failures; inspect its summary.
    if ($result -match '(?im)^WARNING:.*(?:[1-9]\d* app removal\(s\) failed|Unable to verify if all apps were uninstalled successfully|Script execution was cancelled)') {
        throw 'Win11Debloat reported app removal failure, uncertainty or cancellation.'
    }
    $failures = [regex]::Matches($result, '(?im)^WARNING:\s*([1-9]\d*) feature change\(s\) failed')
    if ($failures.Count -gt 0) {
        # The one Store DB ACL-denied failure was already observed and accepted
        # in the saved run. Do not take ownership or bypass its permissions.
        $known = $result -match '(?im)^WARNING: Failed to restrict ACL for store database[^\r\n]*store\.db[^\r\n]*Access[^\r\n]*denied'
        if ($failures.Count -eq 1 -and $failures[0].Groups[1].Value -eq '1' -and $known) {
            Write-Warning 'Known Store search suggestions ACL failure; continuing with the remaining stages. See transcript.'
        } else {
            throw 'Win11Debloat reported feature failure(s). Review the transcript before continuing.'
        }
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
