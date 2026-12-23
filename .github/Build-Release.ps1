#requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('\Av(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z')]
    [string]$Tag,
    [Parameter(Mandatory)]
    [string]$OutputDirectory
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $repo 'Install.ps1'
$tracked = @(git -C $repo ls-files --stage)
if ($LASTEXITCODE -ne 0) { throw 'Could not read the tracked files.' }
$regularFiles = @(foreach ($line in $tracked) {
    if ($line -cmatch '^100(?:644|755) [a-f0-9]+ 0\t(.+)$') { $Matches[1] }
})

$problems = @(
    foreach ($relative in ($regularFiles | Where-Object { $_.EndsWith('.ps1', [StringComparison]::OrdinalIgnoreCase) })) {
        $tokens = $null
        $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $relative), [ref]$tokens, [ref]$errors)
        foreach ($errorRecord in $errors) {
            '{0}:{1}: {2}' -f $relative, $errorRecord.Extent.StartLineNumber, $errorRecord.Message
        }
    }
)
if ($problems.Count) { throw ("PowerShell syntax validation failed:`n" + ($problems -join "`n")) }

$files = @(& $installer -ListPackageFiles)
if ($files.Count -eq 0) { throw 'The distribution file list is empty.' }
foreach ($relative in $files) {
    $path = Join-Path $repo $relative
    if ($relative -cnotin $regularFiles -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Required toolkit file is missing or not tracked as a regular file: $relative"
    }
    $file = Get-Item -LiteralPath $path -Force
    if ($file.Length -eq 0 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Toolkit file is empty or a reparse point: $relative"
    }
}
foreach ($relative in ($regularFiles | Where-Object { $_.EndsWith('.json', [StringComparison]::OrdinalIgnoreCase) })) {
    $json = Get-Content -LiteralPath (Join-Path $repo $relative) -Encoding UTF8 -Raw
    if ([string]::IsNullOrWhiteSpace($json)) { throw "Empty JSON file: $relative" }
    try { $data = ConvertFrom-Json -InputObject $json } catch { throw "Invalid JSON in ${relative}: $_" }
    if ($relative -ceq 'CTT/CTT-NUCLEAR-v1.json' -and
        (-not $json.TrimStart().StartsWith('[') -or $data.Count -eq 0 -or
         @($data | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count -gt 0)) {
        throw 'The WinUtil preset must be a nonempty JSON array of selection IDs.'
    }
}

$output = New-Item -ItemType Directory -Path $OutputDirectory -Force
$zipName = "G15-Power-Optimizer-$Tag.zip"
$zipPath = Join-Path $output.FullName $zipName
$sumsPath = Join-Path $output.FullName 'SHA256SUMS.txt'
if ((Test-Path -LiteralPath $zipPath) -or (Test-Path -LiteralPath $sumsPath)) {
    throw 'Release output already exists. Build into a fresh directory.'
}

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::Open($zipPath, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($relative in $files) {
        $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, (Join-Path $repo $relative), $relative)
    }
} finally {
    $archive.Dispose()
}

& $installer -CheckPackage $zipPath
$archive = [IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    foreach ($entry in $archive.Entries) {
        $sourceHash = (Get-FileHash -LiteralPath (Join-Path $repo $entry.FullName) -Algorithm SHA256).Hash
        $stream = $entry.Open()
        try {
            if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $sourceHash) {
                throw "Packaged content differs from the checkout: $($entry.FullName)"
            }
        } finally {
            $stream.Dispose()
        }
    }
} finally {
    $archive.Dispose()
}
$hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($sumsPath, "$hash  $zipName`n", [Text.Encoding]::ASCII)
Write-Host "Validated PowerShell syntax and JSON, and verified all $($files.Count) files in $zipName."
