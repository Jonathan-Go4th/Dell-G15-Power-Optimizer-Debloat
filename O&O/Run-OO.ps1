#requires -Version 5.1
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [switch]$KeepOneDrive,
    [switch]$KeepOutlook,
    [switch]$KeepLockScreen
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Official x64 download, pinned by the vendor's SHA-256 for build 3.8.1146.
# The URL itself is rolling; a different build is rejected, never executed.
$version = '3.8.1146'
$hash = '0E0B21F1FD5FFDECE974F54C77095ED6A734ED7DCB79B191D250A86C8EE68482'
$url = 'https://dl5.oo-software.com/files/ooshutup10/OOSU10.exe'
$config = Join-Path $PSScriptRoot 'Dell-G15-OO-Nuclear-2026-12-17.cfg'
$cache = Join-Path $env:LOCALAPPDATA "G15-Toolkit\Downloads\OO-$version"
$exe = Join-Path $cache 'OOSU10.exe'
if (!(Test-Path -LiteralPath $config -PathType Leaf)) { throw "Missing O&O configuration: $config" }
New-Item -ItemType Directory -Path $cache -Force | Out-Null

if (!(Test-Path -LiteralPath $exe -PathType Leaf)) {
    $download = Join-Path $cache ([guid]::NewGuid().ToString('N') + '.exe')
    try {
        Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $download
        if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $hash) {
            throw "O&O download does not match pinned $version. Vendor URL may have changed."
        }
        Move-Item -LiteralPath $download -Destination $exe
    } finally {
        Remove-Item -LiteralPath $download -Force -ErrorAction SilentlyContinue
    }
}
if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $hash) {
    throw "Cached O&O binary is not pinned $version. Remove the invalid cached file: $exe"
}
$sig = Get-AuthenticodeSignature -LiteralPath $exe
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O&O Software GmbH') {
    throw 'O&O publisher signature could not be verified.'
}
# Both + and - are active imports. Omit protected IDs entirely, not flip them.
$omit = @()
if ($KeepOneDrive) { $omit += @('O001','O003') }
if ($KeepOneDrive -or $KeepOutlook) { $omit += @('F010','F011','F012','F013') }
if ($KeepOutlook) {
    $omit += @('F001','F022','F023','F021','F006','P107','P036','P120','P037',
        'P111','P038','P021','P040','P022','P041','P024')
}
if ($KeepOutlook -or $KeepLockScreen) { $omit += @('P010','P047','P019') }
if ($KeepLockScreen) { $omit += @('K001','K002','K005') }

$work = $null
try {
    if ($omit.Count) {
        $lines = @(Get-Content -LiteralPath $config -Encoding UTF8)
        foreach ($id in $omit) {
            if (@($lines | Where-Object { $_ -match ('^' + [regex]::Escape($id) + '\s+[+-]') }).Count -ne 1) {
                throw "Expected exactly one O&O preservation target: $id. Review the preset before running."
            }
        }
        $work = Join-Path $env:TEMP ('G15-OO-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $work | Out-Null
        $config = Join-Path $work 'Runtime-OO.cfg'
        $filtered = @(foreach ($line in $lines) {
            if ($line -match '^([A-Z][0-9]{3})\s+[+-]' -and $Matches[1] -in $omit) { continue }
            $line
        })
        [IO.File]::WriteAllLines($config, [string[]]$filtered, [Text.UTF8Encoding]::new($false))
        Write-Host ('O&O omitted: ' + ($omit -join ', '))
    }
    # Original cfg header: OOSU10.exe <path to file> /quiet
    $p = Start-Process -FilePath $exe -ArgumentList ('"{0}" /quiet' -f $config) -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "O&O exited with code $($p.ExitCode)." }
    Write-Host "O&O $version exited successfully; no per-setting result is exposed by /quiet."
} finally {
    if ($work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
