#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(Mandatory, ParameterSetName = 'ListPackage')]
    [switch]$ListPackageFiles,
    [Parameter(Mandatory, ParameterSetName = 'CheckPackage')]
    [string]$CheckPackage
)

# Keep functions and preference changes scoped when invoked through Invoke-Expression.
& {
    param([switch]$ListPackageFiles, [string]$CheckPackage)
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $repository = 'Jonathan-Go4th/Dell-G15-Power-Optimizer-Debloat'
    $versionPattern = '\Av(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z'
    $packageFiles = @(
        'Install.ps1'
        'README.md'
        'LICENSE'
        'Start-G15.cmd'
        'Start-G15.ps1'
        'CTT/CTT-NUCLEAR-v1.json'
        'CTT/Run-CTT.ps1'
        'Debloat/Debloat-audit.ps1'
        'Debloat/Debloat.md'
        'Debloat/G15-Precision-Debloat.ps1'
        'Debloat/Run-Debloat.ps1'
        'Final/G15-PostDebloat-Check.ps1'
        'Final/G15-PostDebloat-Final.ps1'
        'O&O/Dell-G15-OO-Nuclear-2026-12-17.cfg'
        'O&O/Run-OO.ps1'
        'Other_Optimization/Battery-Mode-Optimization.ps1'
        'Power/Battery-Mode-Optimization.ps1'
        'Power/G15-Power-Optimization.ps1'
        'Power/Power-Optimization-Guide.md'
        'Power/Run-Power-Optimization.ps1'
        'Raphire/Run-Raphire.ps1'
    )
    $maxZipSize = 25MB
    $maxExpandedSize = 64MB

    function Test-InstallRequirements {
        if ($PSVersionTable.PSEdition -ne 'Desktop' -or
            $PSVersionTable.PSVersion -lt [version]'5.1' -or
            -not [Environment]::Is64BitProcess) {
            throw 'Run the installer in 64-bit Windows PowerShell 5.1 as Administrator.'
        }
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = [Security.Principal.WindowsPrincipal]::new($identity)
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Open Windows PowerShell with Run as administrator and rerun the installer.'
        }

        $os = Get-CimInstance -ClassName Win32_OperatingSystem
        Write-Host ('Windows: {0} (build {1})' -f $os.Caption, $os.BuildNumber)
        if ([int]$os.ProductType -ne 1 -or [int]$os.BuildNumber -lt 22000) {
            throw 'The toolkit requires Windows 11 client (build 22000 or later).'
        }

        try {
            $system = Get-CimInstance -ClassName Win32_ComputerSystem
            $processors = @(Get-CimInstance -ClassName Win32_Processor)
            Write-Host ('Computer: {0} {1}' -f $system.Manufacturer, $system.Model)
            Write-Host ('CPU: {0}' -f ($processors.Name -join ', '))
            if ($system.Manufacturer -notmatch '^Dell\b' -or $system.Model -notmatch '\bG15 5530\b' -or
                $processors.Count -ne 1 -or $processors[0].Name -notmatch '\bi5-13450HX\b') {
                Write-Warning 'This configuration is untested. Start with Audit dump and review compatibility before applying changes.'
            }
        } catch {
            Write-Warning "Could not identify the Dell model or CPU. Review compatibility before applying changes. $($_.Exception.Message)"
        }
    }

    function Get-StableRelease {
        $api = "https://api.github.com/repos/$repository/releases/latest"
        try {
            $release = Invoke-RestMethod -Uri $api -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 30 -Headers @{
                'Accept' = 'application/vnd.github+json'
                'User-Agent' = 'G15-Power-Optimizer'
                'X-GitHub-Api-Version' = '2022-11-28'
            }
        } catch {
            if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) {
                throw "GitHub has no accessible published stable release for $repository. Check the repository's Releases page."
            }
            throw "Could not query GitHub Releases. Check Internet access or try again later. $($_.Exception.Message)"
        }
        if ($release.draft -isnot [bool] -or $release.draft -or
            $release.prerelease -isnot [bool] -or $release.prerelease -or
            -not $release.published_at -or $release.tag_name -cnotmatch $versionPattern) {
            throw 'GitHub did not return a published stable release tagged vMAJOR.MINOR.PATCH.'
        }
        return $release
    }

    function Get-ReleaseAsset($Release, [string]$Name, [long]$MaxSize) {
        $assets = @($Release.assets | Where-Object { $_.name -ceq $Name })
        $url = "https://github.com/$repository/releases/download/$($Release.tag_name)/$Name"
        if ($assets.Count -ne 1 -or $assets[0].state -cne 'uploaded' -or
            $assets[0].browser_download_url -cne $url -or
            $assets[0].size -lt 1 -or $assets[0].size -gt $MaxSize -or
            $assets[0].digest -cnotmatch '\Asha256:[a-fA-F0-9]{64}\z') {
            throw "Missing or unexpected GitHub release asset: $Name"
        }
        return $assets[0]
    }

    function Save-ReleaseAsset($Asset, [string]$Destination) {
        try {
            Invoke-WebRequest -Uri $Asset.browser_download_url -UseBasicParsing -MaximumRedirection 3 -TimeoutSec 90 -OutFile $Destination
        } catch {
            throw "Could not download $($Asset.name). Retry the installer after checking your connection. $($_.Exception.Message)"
        }
        $file = Get-Item -LiteralPath $Destination
        $hash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash
        if ($file.Length -ne $Asset.size -or $hash -ne $Asset.digest.Substring(7)) {
            throw "GitHub asset size or SHA-256 did not match for $($Asset.name)."
        }
        return $hash
    }

    function Read-ReleaseChecksum([string]$Path, [string]$ZipName) {
        $lines = @(Get-Content -LiteralPath $Path -Encoding Ascii)
        $pattern = '\A([a-fA-F0-9]{64})  ' + [regex]::Escape($ZipName) + '\z'
        if ($lines.Count -ne 1 -or $lines[0] -cnotmatch $pattern) {
            throw "SHA256SUMS.txt must contain exactly one SHA-256 entry for $ZipName."
        }
        return $Matches[1]
    }

    function Get-ArchiveEntries($Archive) {
        $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $expandedSize = 0L
        foreach ($entry in $Archive.Entries) {
            # Exact forward-slash paths rule out traversal, absolute paths, ADS,
            # Windows name aliases and additional payloads before any file is written.
            $name = $entry.FullName
            $unixType = ($entry.ExternalAttributes -shr 16) -band 0xF000
            if ($name -cnotin $packageFiles -or -not $seen.Add($name) -or
                ($entry.ExternalAttributes -band 0x410) -ne 0 -or
                $unixType -notin @(0, 0x8000) -or $entry.Length -lt 1) {
                throw "Unexpected or unsafe archive entry: $name"
            }
            if ($entry.Length -gt ($maxExpandedSize - $expandedSize)) {
                throw 'Release archive exceeds the allowed expanded size.'
            }
            $expandedSize += $entry.Length
        }
        if ($seen.Count -ne $packageFiles.Count) {
            $missing = $packageFiles | Where-Object { -not $seen.Contains($_) }
            throw ('Required toolkit files missing from ZIP: ' + ($missing -join ', '))
        }
        return $Archive.Entries
    }

    function Expand-VerifiedPackage([string]$Zip, [string]$Destination) {
        $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
        try {
            $entries = @(Get-ArchiveEntries $archive)
            $buffer = New-Object byte[] 65536
            foreach ($entry in $entries) {
                $target = Join-Path $Destination $entry.FullName.Replace('/', '\')
                $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
                $source = $entry.Open()
                try {
                    $output = [IO.File]::Open($target, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
                    try {
                        $remaining = $entry.Length
                        while ($remaining -gt 0) {
                            $count = $source.Read($buffer, 0, [int][Math]::Min($buffer.Length, $remaining))
                            if ($count -eq 0) { throw "Truncated archive entry: $($entry.FullName)" }
                            $output.Write($buffer, 0, $count)
                            $remaining -= $count
                        }
                        if ($source.ReadByte() -ne -1) { throw "Incorrect archive entry size: $($entry.FullName)" }
                    } finally {
                        $output.Dispose()
                    }
                } finally {
                    $source.Dispose()
                }
            }
        } finally {
            $archive.Dispose()
        }
    }

    function Assert-LocalDirectory([string]$Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Expected a local directory without a reparse point: $Path"
        }
    }

    function Get-InstallRoot {
        $programFiles = [Environment]::GetFolderPath([Environment+SpecialFolder]::ProgramFiles)
        if ($programFiles -notmatch '\A[A-Za-z]:\\') { throw 'Could not find a local Program Files directory.' }
        Assert-LocalDirectory $programFiles
        $root = Join-Path $programFiles 'Dell G15 Power Optimizer'
        # Create the root with its ACL in place from the start. Existing roots
        # must already be owned by Administrators with this protected DACL.
        $sections = [Security.AccessControl.AccessControlSections]'Owner,Access'
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $acl.SetSecurityDescriptorSddlForm('O:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)', $sections)
        $null = [IO.Directory]::CreateDirectory($root, $acl)
        Assert-LocalDirectory $root
        if ((Get-Acl -LiteralPath $root).GetSecurityDescriptorSddlForm($sections) -cne
            $acl.GetSecurityDescriptorSddlForm($sections)) {
            throw "The installation directory has unexpected ownership or permissions: $root"
        }
        return $root
    }

    function Assert-InstalledPackage([string]$Installed, [string]$Verified) {
        Assert-LocalDirectory $Installed
        $directories = @('') + @($packageFiles | ForEach-Object {
            [IO.Path]::GetDirectoryName($_)
        } | Where-Object { $_ } | Sort-Object -Unique)
        foreach ($directory in $directories) {
            $path = if ($directory) { Join-Path $Installed $directory } else { $Installed }
            Assert-LocalDirectory $path
            foreach ($item in (Get-ChildItem -LiteralPath $path -Force)) {
                $relative = if ($directory) { "$directory/$($item.Name)" } else { $item.Name }
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                    ($item.PSIsContainer -and $relative -cnotin $directories) -or
                    (-not $item.PSIsContainer -and $relative -cnotin $packageFiles)) {
                    throw "Unexpected content in the existing installation: $($item.FullName)"
                }
            }
        }
        foreach ($path in $packageFiles) {
            $existing = Join-Path $Installed $path
            if (-not (Test-Path -LiteralPath $existing -PathType Leaf) -or
                (Get-FileHash -LiteralPath $existing -Algorithm SHA256).Hash -ne
                (Get-FileHash -LiteralPath (Join-Path $Verified $path) -Algorithm SHA256).Hash) {
                throw "Existing installation differs from the verified release at $existing. Move the version directory aside and retry."
            }
        }
    }

    # The release builder uses these read-only modes before uploading the ZIP.
    if ($ListPackageFiles) { return $packageFiles }
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    if ($CheckPackage) {
        $zip = Get-Item -LiteralPath $CheckPackage
        if ($zip.Length -gt $maxZipSize) { throw 'Release ZIP exceeds the allowed size.' }
        $archive = [IO.Compression.ZipFile]::OpenRead($zip.FullName)
        try { $null = Get-ArchiveEntries $archive } finally { $archive.Dispose() }
        return
    }

    Test-InstallRequirements
    $priorTls = [Net.ServicePointManager]::SecurityProtocol
    $staging = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $release = Get-StableRelease
        $tag = $release.tag_name
        $zipName = "G15-Power-Optimizer-$tag.zip"
        if (@($release.assets).Count -ne 2) { throw "Unexpected number of release assets for $tag." }
        $zipAsset = Get-ReleaseAsset $release $zipName $maxZipSize
        $sumsAsset = Get-ReleaseAsset $release 'SHA256SUMS.txt' 256

        $root = Get-InstallRoot
        $installPath = Join-Path $root $tag
        $staging = Join-Path $root ('.install-' + [guid]::NewGuid().ToString('N'))
        $null = [IO.Directory]::CreateDirectory($staging)
        $sums = Join-Path $staging 'SHA256SUMS.txt'
        $zip = Join-Path $staging $zipName
        Write-Host "Downloading release $tag from GitHub."
        $null = Save-ReleaseAsset $sumsAsset $sums
        $expectedHash = Read-ReleaseChecksum $sums $zipName
        if ($expectedHash -ne $zipAsset.digest.Substring(7)) { throw 'Release checksums disagree about the ZIP SHA-256.' }
        if ((Save-ReleaseAsset $zipAsset $zip) -ne $expectedHash) { throw 'Release ZIP SHA-256 mismatch.' }

        $verified = Join-Path $staging 'toolkit'
        Expand-VerifiedPackage $zip $verified
        # Rename within Program Files so an interrupted install cannot expose a
        # half-populated version directory. Concurrent installs verify the winner.
        try {
            [IO.Directory]::Move($verified, $installPath)
        } catch [IO.IOException] {
            if (-not (Test-Path -LiteralPath $installPath -PathType Container)) {
                throw
            }

            Assert-LocalDirectory $installPath

            try {
                Assert-InstalledPackage $installPath $verified
                Write-Host 'Existing installation verified.' -ForegroundColor Green
            } catch {
                $reason = $_.Exception.Message

                Write-Host ''
                Write-Warning 'Existing installation failed integrity verification.'
                Write-Host $reason
                Write-Host ''
                Write-Host 'The installed files may be outdated, modified or corrupted.'
                Write-Host ''
                Write-Host '1. Back up existing installation and reinstall'
                Write-Host '0. Exit without making changes'
                Write-Host ''

                $choice = Read-Host 'Select option'

                if ($choice -ne '1') {
                    Write-Host 'Installation cancelled. Existing installation preserved.'
                    return
                }

                Assert-LocalDirectory $installPath

                $backupName = '{0}-backup-{1}-{2}' -f `
                    $tag, `
                    (Get-Date -Format 'yyyyMMdd-HHmmss'), `
                    ([guid]::NewGuid().ToString('N').Substring(0, 8))

                $backupPath = Join-Path $root $backupName

                [IO.Directory]::Move($installPath, $backupPath)

                Write-Host "Previous installation backed up to:"
                Write-Host $backupPath

                try {
                    [IO.Directory]::Move($verified, $installPath)
                } catch {
                    $replacementError = $_

                    try {
                        if (Test-Path -LiteralPath $installPath) {
                            throw 'Installation destination is occupied.'
                        }

                        [IO.Directory]::Move($backupPath, $installPath)
                        Write-Warning 'Replacement failed. Previous installation restored.'
                    } catch {
                        throw "Replacement and automatic recovery failed. Your previous installation is preserved at $backupPath. Recovery error: $($_.Exception.Message)"
                    }

                    throw $replacementError
                }

                Write-Host 'Verified package reinstalled successfully.' -ForegroundColor Green
            }
        }
    } finally {
        [Net.ServicePointManager]::SecurityProtocol = $priorTls
        if ($staging -and (Test-Path -LiteralPath $staging -PathType Container)) {
            try {
                Assert-LocalDirectory $staging
                $resolved = (Get-Item -LiteralPath $staging -Force).FullName
                if ([IO.Path]::GetDirectoryName($resolved) -ine $root) { throw 'Unexpected staging location.' }
                [IO.Directory]::Delete($resolved, $true)
            } catch {
                Write-Warning "Could not remove staging directory $staging. $($_.Exception.Message)"
            }
        }
    }

    Write-Host "Verified toolkit $tag in $installPath"
    $launcher = Join-Path $installPath 'Start-G15.ps1'
    Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WorkingDirectory $installPath `
        -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -NoExit -File "{0}"' -f $launcher)
} -ListPackageFiles:$ListPackageFiles -CheckPackage $CheckPackage
