<#
.SYNOPSIS
    One-click release installer / updater / uninstaller for SpireAdvisor & SpireNet (Slay the Spire 2).
.DESCRIPTION
    Downloads official prebuilt releases from YuuLuo/spire-advisor and YuuLuo/spirenet,
    verifies SHA-256 checksums, validates the local Slay the Spire 2 game version,
    installs the mod into <GameDir>\mods\SpireAdvisor (preserving existing config & models),
    and places .pt weights into %LOCALAPPDATA%\SpireAdvisor\models\.
.EXAMPLE
    irm https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1 | iex
.EXAMPLE
    .\install.ps1 -Roles ironclad,silent
.EXAMPLE
    .\install.ps1 -GameDir "G:\SteamLibrary\steamapps\common\Slay the Spire 2" -Mirror "https://gh-proxy.com/"
.EXAMPLE
    .\install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$GameDir = "",
    [string]$ModelsDir = "",
    [string[]]$Roles = @("all"),
    [string]$AdvisorTag = "latest",
    [string]$WeightsTag = "latest",
    [string]$Mirror = "",
    [string]$LocalAdvisorZip = "",
    [string]$LocalWeightsPath = "",
    [switch]$SkipVersionCheck,
    [switch]$Uninstall,
    [switch]$PurgeData,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Write-Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    [OK] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "    [WARN] $msg" -ForegroundColor Yellow }

function Get-SteamLibraryPaths {
    $steamPaths = New-Object System.Collections.Generic.List[string]
    $regKeys = @(
        @{ Path = "HKCU:\Software\Valve\Steam"; Name = "SteamPath" },
        @{ Path = "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam"; Name = "InstallPath" },
        @{ Path = "HKLM:\SOFTWARE\Valve\Steam"; Name = "InstallPath" }
    )
    foreach ($rk in $regKeys) {
        if (Test-Path $rk.Path) {
            $val = (Get-ItemProperty -Path $rk.Path -Name $rk.Name -ErrorAction SilentlyContinue).($rk.Name)
            if ($val -and (Test-Path $val)) {
                $norm = $val.Replace('/', '\').TrimEnd('\')
                if (-not $steamPaths.Contains($norm)) { $steamPaths.Add($norm) }
            }
        }
    }

    $libs = New-Object System.Collections.Generic.List[string]
    foreach ($sp in $steamPaths) {
        if (-not $libs.Contains($sp)) { $libs.Add($sp) }
        $vdf = Join-Path $sp "steamapps\libraryfolders.vdf"
        if (Test-Path $vdf) {
            $content = Get-Content -Path $vdf -Raw -Encoding UTF8
            $matches = [regex]::Matches($content, '"path"\s+"([^"]+)"')
            foreach ($m in $matches) {
                $libPath = $m.Groups[1].Value.Replace('\\', '\').TrimEnd('\')
                if ($libPath -and -not $libs.Contains($libPath)) {
                    $libs.Add($libPath)
                }
            }
        }
    }
    return $libs
}

function Find-Sts2GameDir {
    param([string]$ExplicitDir)
    if ($ExplicitDir) {
        $d = $ExplicitDir.TrimEnd('\', '/')
        if (-not (Test-Path $d)) {
            throw "Specified -GameDir does not exist: $d"
        }
        return $d
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($lib in (Get-SteamLibraryPaths)) {
        $candidates.Add((Join-Path $lib "steamapps\common\Slay the Spire 2"))
    }
    $candidates.Add("C:\Program Files (x86)\Steam\steamapps\common\Slay the Spire 2")
    $candidates.Add("C:\Program Files\Steam\steamapps\common\Slay the Spire 2")

    foreach ($c in $candidates) {
        if ((Test-Path (Join-Path $c "SlayTheSpire2.exe")) -or (Test-Path (Join-Path $c "release_info.json"))) {
            return $c
        }
    }

    if ($Yes) {
        throw "Could not auto-detect Slay the Spire 2 directory. Pass -GameDir explicitly."
    }

    $inputDir = Read-Host "Could not auto-detect Slay the Spire 2. Enter game folder path (e.g. G:\SteamLibrary\steamapps\common\Slay the Spire 2)"
    $inputDir = $inputDir.Trim().Trim('"').TrimEnd('\', '/')
    if (-not $inputDir -or -not (Test-Path $inputDir)) {
        throw "Invalid game directory: $inputDir"
    }
    return $inputDir
}

function Get-GitHubRelease {
    param(
        [string]$Repo,
        [string]$Tag
    )
    $endpoint = if ($Tag -eq "latest" -or -not $Tag) {
        "https://api.github.com/repos/$Repo/releases/latest"
    } else {
        "https://api.github.com/repos/$Repo/releases/tags/$Tag"
    }
    $headers = @{
        "User-Agent" = "spire-advisor-installer"
        "Accept"     = "application/vnd.github+json"
    }
    return Invoke-RestMethod -Uri $endpoint -Headers $headers -TimeoutSec 30
}

function Find-Sha256InReleaseBody {
    param(
        [string]$Body,
        [string]$FileName
    )
    if (-not $Body -or -not $FileName) { return $null }
    $escaped = [regex]::Escape($FileName)
    # Match either: "<sha256> <filename>" or "<filename> ... <sha256>" on the same line/table row
    foreach ($line in ($Body -split "`r?`n")) {
        if ($line -match $escaped) {
            if ($line -match '([0-9a-fA-F]{64})') {
                return $Matches[1].ToLowerInvariant()
            }
        }
    }
    return $null
}

function Format-DownloadUrl {
    param(
        [string]$Url,
        [string]$MirrorPrefix
    )
    if (-not $MirrorPrefix) { return $Url }
    $prefix = $MirrorPrefix.TrimEnd('/') + "/"
    return "$prefix$Url"
}

function Invoke-DownloadWithVerify {
    param(
        [string]$Url,
        [string]$DestPath,
        [string]$ExpectedSha256,
        [string]$MirrorPrefix
    )
    $finalUrl = Format-DownloadUrl -Url $Url -MirrorPrefix $MirrorPrefix
    $parent = Split-Path -Parent $DestPath
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    if (Test-Path $DestPath) {
        if ($ExpectedSha256) {
            $existingHash = (Get-FileHash -Path $DestPath -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($existingHash -eq $ExpectedSha256) {
                Write-Ok "Cached file verified (SHA-256 match): $(Split-Path -Leaf $DestPath)"
                return
            }
        }
    }

    $curl = Get-Command "curl.exe" -ErrorAction SilentlyContinue
    if ($curl) {
        Write-Host "    Downloading: $finalUrl"
        & $curl.Source -L -C - --retry 5 --retry-delay 3 --ssl-no-revoke --fail --progress-bar -o $DestPath $finalUrl
        if ($LASTEXITCODE -ne 0) {
            Write-Warn "Resumed curl exited with $LASTEXITCODE; retrying fresh download..."
            Remove-Item -Force -ErrorAction SilentlyContinue $DestPath
            & $curl.Source -L --retry 5 --retry-delay 3 --ssl-no-revoke --fail --progress-bar -o $DestPath $finalUrl
            if ($LASTEXITCODE -ne 0) {
                throw "Download failed (curl exit code $LASTEXITCODE): $finalUrl"
            }
        }
    } else {
        Write-Host "    Downloading (Invoke-WebRequest): $finalUrl"
        Invoke-WebRequest -Uri $finalUrl -OutFile $DestPath -TimeoutSec 300
    }

    if ($ExpectedSha256) {
        $actual = (Get-FileHash -Path $DestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $ExpectedSha256) {
            Remove-Item -Force -ErrorAction SilentlyContinue $DestPath
            throw "SHA-256 mismatch for $(Split-Path -Leaf $DestPath)! Expected: $ExpectedSha256, Actual: $actual"
        }
        Write-Ok "SHA-256 verified: $actual"
    } else {
        Write-Warn "No SHA-256 found in release notes for $(Split-Path -Leaf $DestPath); skipped hash check."
    }
}

function Assert-GameVersion {
    param(
        [string]$GameRoot,
        [string]$ExpectedVersion
    )
    if ($SkipVersionCheck) {
        Write-Warn "Skipping game version check (-SkipVersionCheck)."
        return
    }
    $releaseInfoPath = Join-Path $GameRoot "release_info.json"
    if (-not (Test-Path $releaseInfoPath)) {
        throw "Missing release_info.json in $GameRoot. Cannot verify game version (use -SkipVersionCheck to bypass)."
    }
    $info = Get-Content -Path $releaseInfoPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($info.version -ne $ExpectedVersion) {
        throw "Game version mismatch! Found '$($info.version)' in release_info.json, expected '$ExpectedVersion'. Use -SkipVersionCheck to force."
    }
    Write-Ok "Game version verified: $($info.version) (commit $($info.commit))"
}

function Invoke-Uninstall {
    param(
        [string]$GameRoot,
        [string]$TargetModelsDir,
        [switch]$Purge
    )
    Write-Step "Uninstalling SpireAdvisor..."
    $modTarget = Join-Path $GameRoot "mods\SpireAdvisor"
    if (Test-Path $modTarget) {
        Remove-Item -Recurse -Force $modTarget
        Write-Ok "Removed mod directory: $modTarget"
    } else {
        Write-Warn "Mod directory not found (already removed): $modTarget"
    }

    if ($Purge) {
        $appDataDir = Split-Path -Parent $TargetModelsDir
        if (Test-Path $appDataDir) {
            Remove-Item -Recurse -Force $appDataDir
            Write-Ok "Purged data directory: $appDataDir"
        }
    } else {
        Write-Host "    Kept models & config in $(Split-Path -Parent $TargetModelsDir) (pass -PurgeData to remove)."
    }
}

function Install-ModFromZip {
    param(
        [string]$ZipPath,
        [string]$GameRoot,
        [string]$WorkDir
    )
    $extractDir = Join-Path $WorkDir "advisor_extract"
    if (Test-Path $extractDir) { Remove-Item -Recurse -Force $extractDir }
    Expand-Archive -Path $ZipPath -DestinationPath $extractDir -Force

    $dllFile = Get-ChildItem -Path $extractDir -Recurse -Filter "SpireAdvisor.dll" | Select-Object -First 1
    if (-not $dllFile) {
        throw "Invalid SpireAdvisor archive: SpireAdvisor.dll not found inside $ZipPath"
    }
    $sourceModDir = $dllFile.DirectoryName
    if (-not (Test-Path (Join-Path $sourceModDir "SpireAdvisor.json"))) {
        throw "Invalid SpireAdvisor archive: SpireAdvisor.json missing next to SpireAdvisor.dll"
    }

    $modsRoot = Join-Path $GameRoot "mods"
    if (-not (Test-Path $modsRoot)) { New-Item -ItemType Directory -Force -Path $modsRoot | Out-Null }
    $targetModDir = Join-Path $modsRoot "SpireAdvisor"

    $backupDir = Join-Path $WorkDir "mod_backup"
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
    $savedCfg = $null
    $savedModels = $null

    try {
        if (Test-Path $targetModDir) {
            $cfgPath = Join-Path $targetModDir "SpireAdvisor.config.json"
            if (Test-Path $cfgPath) {
                $savedCfg = Join-Path $backupDir "SpireAdvisor.config.json"
                Copy-Item -Force $cfgPath $savedCfg
            }
            $localModels = Join-Path $targetModDir "models"
            if (Test-Path $localModels) {
                $savedModels = Join-Path $backupDir "models"
                Move-Item -Force $localModels $savedModels
            }
            Remove-Item -Recurse -Force $targetModDir
        }

        Copy-Item -Recurse -Force $sourceModDir $targetModDir

        if ($savedCfg -and (Test-Path $savedCfg)) {
            Copy-Item -Force $savedCfg (Join-Path $targetModDir "SpireAdvisor.config.json")
            Write-Ok "Preserved existing SpireAdvisor.config.json"
        }
        if ($savedModels -and (Test-Path $savedModels)) {
            $destLocalModels = Join-Path $targetModDir "models"
            if (Test-Path $destLocalModels) { Remove-Item -Recurse -Force $destLocalModels }
            Move-Item -Force $savedModels $destLocalModels
            Write-Ok "Preserved existing mod-local models/ directory"
        }
    } catch {
        if ($savedModels -and (Test-Path $savedModels)) {
            New-Item -ItemType Directory -Force -Path $targetModDir | Out-Null
            Move-Item -Force $savedModels (Join-Path $targetModDir "models")
        }
        throw
    }

    Write-Ok "Installed SpireAdvisor mod to: $targetModDir"
}

function Install-WeightsFromLocal {
    param(
        [string]$LocalPath,
        [string]$TargetModelsDir,
        [string]$WorkDir
    )
    if (-not (Test-Path $LocalPath)) {
        throw "Local weights path not found: $LocalPath"
    }
    New-Item -ItemType Directory -Force -Path $TargetModelsDir | Out-Null

    $item = Get-Item $LocalPath
    if ($item.PSIsContainer) {
        $pts = Get-ChildItem -Path $LocalPath -Filter "*.pt"
        if (-not $pts) { throw "No .pt files found in $LocalPath" }
        foreach ($pt in $pts) {
            Copy-Item -Force $pt.FullName (Join-Path $TargetModelsDir $pt.Name)
            Write-Ok "Copied $($pt.Name)"
        }
    } elseif ($item.Extension -eq ".zip") {
        $wExtract = Join-Path $WorkDir "weights_extract"
        if (Test-Path $wExtract) { Remove-Item -Recurse -Force $wExtract }
        Expand-Archive -Path $LocalPath -DestinationPath $wExtract -Force
        $pts = Get-ChildItem -Path $wExtract -Recurse -Filter "*.pt"
        if (-not $pts) { throw "No .pt files found inside $LocalPath" }
        foreach ($pt in $pts) {
            Copy-Item -Force $pt.FullName (Join-Path $TargetModelsDir $pt.Name)
            Write-Ok "Installed $($pt.Name)"
        }
    } elseif ($item.Extension -eq ".pt") {
        Copy-Item -Force $item.FullName (Join-Path $TargetModelsDir $item.Name)
        Write-Ok "Copied $($item.Name)"
    } else {
        throw "Unsupported -LocalWeightsPath format (expected .zip, .pt, or folder): $LocalPath"
    }
}

# ==================== Main ====================
$resolvedModelsDir = if ($ModelsDir) { $ModelsDir } else { Join-Path $env:LOCALAPPDATA "SpireAdvisor\models" }

Write-Step "Locating Slay the Spire 2 installation..."
$resolvedGameDir = Find-Sts2GameDir -ExplicitDir $GameDir
Write-Ok "Game directory: $resolvedGameDir"

if ($Uninstall) {
    Invoke-Uninstall -GameRoot $resolvedGameDir -TargetModelsDir $resolvedModelsDir -Purge:$PurgeData
    return
}

$workDir = Join-Path $env:TEMP ("SpireAdvisorInstaller_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$cacheDir = Join-Path $env:TEMP "SpireAdvisorInstaller_Cache"
New-Item -ItemType Directory -Force -Path $workDir | Out-Null
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null

try {
    # 1. Resolve and download SpireAdvisor mod
    $advisorZipPath = $LocalAdvisorZip
    $expectedGameVer = "v0.114.0"

    if (-not $advisorZipPath) {
        Write-Step "Fetching SpireAdvisor release info ($AdvisorTag)..."
        $advRelease = Get-GitHubRelease -Repo "YuuLuo/spire-advisor" -Tag $AdvisorTag
        $advAsset = $advRelease.assets | Where-Object { $_.name -match '^SpireAdvisor-v.*-STS2-.*\.zip$' } | Select-Object -First 1
        if (-not $advAsset) {
            throw "Could not find SpireAdvisor release zip asset in $($advRelease.tag_name)."
        }
        if ($advAsset.name -match 'STS2-(v\d+\.\d+\.\d+)') {
            $expectedGameVer = $Matches[1]
        }
        Write-Step "Checking game version (expected $expectedGameVer)..."
        Assert-GameVersion -GameRoot $resolvedGameDir -ExpectedVersion $expectedGameVer

        $advSha = Find-Sha256InReleaseBody -Body $advRelease.body -FileName $advAsset.name
        $advisorZipPath = Join-Path $cacheDir $advAsset.name
        Write-Step "Downloading $($advAsset.name) ($($advRelease.tag_name))..."
        Invoke-DownloadWithVerify -Url $advAsset.browser_download_url -DestPath $advisorZipPath -ExpectedSha256 $advSha -MirrorPrefix $Mirror
    } else {
        if (-not (Test-Path $advisorZipPath)) { throw "LocalAdvisorZip not found: $advisorZipPath" }
        if ((Split-Path -Leaf $advisorZipPath) -match 'STS2-(v\d+\.\d+\.\d+)') {
            $expectedGameVer = $Matches[1]
        }
        Write-Step "Checking game version (expected $expectedGameVer)..."
        Assert-GameVersion -GameRoot $resolvedGameDir -ExpectedVersion $expectedGameVer
    }

    Write-Step "Installing SpireAdvisor mod..."
    Install-ModFromZip -ZipPath $advisorZipPath -GameRoot $resolvedGameDir -WorkDir $workDir

    # 2. Resolve and install SpireNet weights
    $normalizedRoles = @($Roles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
    if ($normalizedRoles -contains "none") {
        Write-Warn "Skipping model weights installation (-Roles none)."
    } elseif ($LocalWeightsPath) {
        Write-Step "Installing model weights from local path..."
        Install-WeightsFromLocal -LocalPath $LocalWeightsPath -TargetModelsDir $resolvedModelsDir -WorkDir $workDir
    } else {
        Write-Step "Fetching SpireNet release info ($WeightsTag)..."
        $netRelease = Get-GitHubRelease -Repo "YuuLuo/spirenet" -Tag $WeightsTag
        New-Item -ItemType Directory -Force -Path $resolvedModelsDir | Out-Null

        if ($normalizedRoles -contains "all") {
            $packAsset = $netRelease.assets | Where-Object { $_.name -match '^STS2-.*\.zip$' } | Select-Object -First 1
            if ($packAsset) {
                $packSha = Find-Sha256InReleaseBody -Body $netRelease.body -FileName $packAsset.name
                $packZipPath = Join-Path $cacheDir $packAsset.name
                Write-Step "Downloading all-role weights pack $($packAsset.name) ($($netRelease.tag_name))..."
                Invoke-DownloadWithVerify -Url $packAsset.browser_download_url -DestPath $packZipPath -ExpectedSha256 $packSha -MirrorPrefix $Mirror
                Install-WeightsFromLocal -LocalPath $packZipPath -TargetModelsDir $resolvedModelsDir -WorkDir $workDir
            } else {
                $normalizedRoles = @("ironclad", "silent", "defect", "regent", "necrobinder", "fool")
            }
        }

        if (-not ($normalizedRoles -contains "all")) {
            foreach ($role in $normalizedRoles) {
                $prefix = $role.ToUpperInvariant()
                $roleAsset = $netRelease.assets | Where-Object { $_.name -match "^$prefix-.*\.pt$" } | Select-Object -First 1
                if (-not $roleAsset) {
                    Write-Warn "No .pt asset found for role '$role' in $($netRelease.tag_name); skipping."
                    continue
                }
                $roleSha = Find-Sha256InReleaseBody -Body $netRelease.body -FileName $roleAsset.name
                $destPt = Join-Path $resolvedModelsDir $roleAsset.name
                Write-Step "Downloading $role weights ($($roleAsset.name))..."
                Invoke-DownloadWithVerify -Url $roleAsset.browser_download_url -DestPath $destPt -ExpectedSha256 $roleSha -MirrorPrefix $Mirror
            }
        }
    }

    Write-Host ""
    Write-Ok "SpireAdvisor & SpireNet installation complete!"
    Write-Host "    Mod path   : $(Join-Path $resolvedGameDir 'mods\SpireAdvisor')"
    Write-Host "    Models path: $resolvedModelsDir"
    Write-Host "    Next step  : Launch Slay the Spire 2 -> Settings -> Mods -> enable SpireAdvisor (restart once if first time)."
} finally {
    if (Test-Path $workDir) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $workDir
    }
}
