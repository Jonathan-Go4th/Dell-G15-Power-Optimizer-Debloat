#requires -Version 5.1
#requires -RunAsAdministrator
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
# The original cfg header documents: OOSU10.exe <path to file> /quiet
$p = Start-Process -FilePath $exe -ArgumentList ('"{0}" /quiet' -f $config) -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "O&O exited with code $($p.ExitCode)." }
Write-Host "O&O $version exited successfully; no per-setting result is exposed by /quiet."
