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
    .\install.ps1 -Force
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
    [ValidateSet("", "zh", "en")]
    [string]$Lang = "",
    [switch]$Force,
    [switch]$SkipVersionCheck,
    [switch]$Uninstall,
    [switch]$PurgeData,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Resolve-UiLang {
    param([string]$ExplicitLang)
    if ($ExplicitLang -eq "zh" -or $ExplicitLang -eq "en") { return $ExplicitLang }
    try {
        if ((Get-UICulture).TwoLetterISOLanguageName -eq "zh") { return "zh" }
    } catch {}
    return "en"
}

$UI_LANG = Resolve-UiLang -ExplicitLang $Lang

$MSG = @{
    zh = @{
        locating_game       = "正在定位《杀戮尖塔2》安装目录..."
        game_dir            = "游戏目录: {0}"
        prompt_game_dir     = "未能自动检测到《杀戮尖塔2》，请输入游戏目录路径（例如 G:\SteamLibrary\steamapps\common\Slay the Spire 2）"
        checking_release    = "正在检查最新版本信息..."
        mod_up_to_date      = "Mod 已是最新版本 (v{0}) 且文件完整。"
        weights_up_to_date  = "模型权重已是最新且 SHA-256 校验完整。"
        already_installed   = "检测到 SpireAdvisor (v{0}) 及模型权重均已安装且是最新版："
        menu_1              = "  [1] 保持现状并退出（推荐，直接按回车即可）"
        menu_2              = "  [2] 强制重新安装 / 修复（如遇异常或闪退可选此项）"
        menu_3              = "  [3] 卸载 SpireAdvisor"
        menu_prompt         = "请输入选项 [1-3，默认 1]"
        menu_keep           = "已保持现状，未做改动。"
        menu_invalid        = "无效选项，已退出。"
        repairing_mod       = "检测到本地 Mod 文件不完整或版本过旧，将自动修复/升级..."
        skip_mod_step       = "跳过 Mod 覆盖（已是最新 v{0}）。"
        skip_weights_step   = "跳过权重下载（本地 .pt 均已通过校验）。"
        install_done        = "SpireAdvisor & SpireNet 安装完成！"
        next_step           = "下一步：启动《杀戮尖塔2》-> 设置 -> Mods -> 勾选启用 SpireAdvisor（首次启用按提示重启一次）。"
        uninstall_done      = "SpireAdvisor 已卸载。"
    }
    en = @{
        locating_game       = "Locating Slay the Spire 2 installation..."
        game_dir            = "Game directory: {0}"
        prompt_game_dir     = "Could not auto-detect Slay the Spire 2. Enter game folder path (e.g. G:\SteamLibrary\steamapps\common\Slay the Spire 2)"
        checking_release    = "Checking latest release info..."
        mod_up_to_date      = "Mod is already up to date (v{0}) and intact."
        weights_up_to_date  = "Model weights are already up to date and SHA-256 verified."
        already_installed   = "SpireAdvisor (v{0}) and model weights are already installed and up to date:"
        menu_1              = "  [1] Keep current installation and exit (recommended, press Enter)"
        menu_2              = "  [2] Force reinstall / repair (choose this if experiencing issues)"
        menu_3              = "  [3] Uninstall SpireAdvisor"
        menu_prompt         = "Choose an option [1-3, default 1]"
        menu_keep           = "Kept existing installation without changes."
        menu_invalid        = "Invalid choice, exiting."
        repairing_mod       = "Detected incomplete or outdated local mod files; repairing/upgrading..."
        skip_mod_step       = "Skipped mod reinstall (already on v{0})."
        skip_weights_step   = "Skipped weights download (all local .pt files verified)."
        install_done        = "SpireAdvisor & SpireNet installation complete!"
        next_step           = "Next step: Launch Slay the Spire 2 -> Settings -> Mods -> enable SpireAdvisor (restart once if first time)."
        uninstall_done      = "SpireAdvisor uninstalled."
    }
}

function T {
    param([string]$Key, [object[]]$FmtArgs = @())
    $tmpl = $MSG[$UI_LANG][$Key]
    if ($FmtArgs.Count -gt 0) { return ($tmpl -f $FmtArgs) }
    return $tmpl
}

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

    $inputDir = Read-Host (T "prompt_game_dir")
    $inputDir = $inputDir.Trim().Trim('"').TrimEnd('\', '/')
    if (-not $inputDir -or -not (Test-Path $inputDir)) {
        throw "Invalid game directory: $inputDir"
    }
    return $inputDir
}

function Get-GitHubRelease {
    param([string]$Repo, [string]$Tag)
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
    param([string]$Body, [string]$FileName)
    if (-not $Body -or -not $FileName) { return $null }
    $escaped = [regex]::Escape($FileName)
    foreach ($line in ($Body -split "`r?`n")) {
        if ($line -match $escaped) {
            if ($line -match '([0-9a-fA-F]{64})') {
                return $Matches[1].ToLowerInvariant()
            }
        }
    }
    return $null
}

function Get-PtChecksumsFromReleaseBody {
    param([string]$Body)
    $map = @{}
    if (-not $Body) { return $map }
    foreach ($line in ($Body -split "`r?`n")) {
        if ($line -match '([0-9a-fA-F]{64})\s+([^\s`|]+\.pt)') {
            $map[$Matches[2]] = $Matches[1].ToLowerInvariant()
        } elseif ($line -match '([^\s`|]+\.pt).*?([0-9a-fA-F]{64})') {
            $map[$Matches[1]] = $Matches[2].ToLowerInvariant()
        }
    }
    return $map
}

function Format-DownloadUrl {
    param([string]$Url, [string]$MirrorPrefix)
    if (-not $MirrorPrefix) { return $Url }
    $prefix = $MirrorPrefix.TrimEnd('/') + "/"
    return "$prefix$Url"
}

function Invoke-DownloadWithVerify {
    param(
        [string]$Url,
        [string]$DestPath,
        [string]$ExpectedSha256,
        [string]$MirrorPrefix,
        [switch]$ForceDownload
    )
    $finalUrl = Format-DownloadUrl -Url $Url -MirrorPrefix $MirrorPrefix
    $parent = Split-Path -Parent $DestPath
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    if ((-not $ForceDownload) -and (Test-Path $DestPath) -and $ExpectedSha256) {
        $existingHash = (Get-FileHash -Path $DestPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($existingHash -eq $ExpectedSha256) {
            Write-Ok "Cached file verified (SHA-256 match): $(Split-Path -Leaf $DestPath)"
            return
        }
    }

    if ($ForceDownload -and (Test-Path $DestPath)) {
        Remove-Item -Force -ErrorAction SilentlyContinue $DestPath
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
    param([string]$GameRoot, [string]$ExpectedVersion)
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

function Test-ModUpToDate {
    param([string]$GameRoot, [string]$ExpectedModVersion)
    $modDir = Join-Path $GameRoot "mods\SpireAdvisor"
    $required = @(
        "SpireAdvisor.dll",
        "SpireAdvisor.json",
        "server\advisor_server.py",
        "vocab\vocab.json"
    )
    foreach ($rel in $required) {
        if (-not (Test-Path (Join-Path $modDir $rel))) {
            return $false
        }
    }
    if (-not $ExpectedModVersion) { return $true }
    try {
        $manifest = Get-Content -Path (Join-Path $modDir "SpireAdvisor.json") -Raw -Encoding UTF8 | ConvertFrom-Json
        $localVer = ([string]$manifest.version).Trim().TrimStart('v')
        $targetVer = $ExpectedModVersion.Trim().TrimStart('v')
        return ($localVer -eq $targetVer)
    } catch {
        return $false
    }
}

function Test-WeightsUpToDate {
    param(
        [string]$TargetModelsDir,
        [string[]]$NormalizedRoles,
        [object]$NetRelease
    )
    if ($NormalizedRoles -contains "none") { return $true }
    if (-not (Test-Path $TargetModelsDir)) { return $false }

    $checksumMap = Get-PtChecksumsFromReleaseBody -Body $NetRelease.body
    if ($checksumMap.Count -eq 0) { return $false }

    $expectedFiles = New-Object System.Collections.Generic.List[string]
    if ($NormalizedRoles -contains "all") {
        foreach ($k in $checksumMap.Keys) { $expectedFiles.Add($k) }
    } else {
        foreach ($role in $NormalizedRoles) {
            $prefix = $role.ToUpperInvariant() + "-"
            $matched = $checksumMap.Keys | Where-Object { $_ -like "$prefix*" } | Select-Object -First 1
            if (-not $matched) { return $false }
            $expectedFiles.Add($matched)
        }
    }

    if ($expectedFiles.Count -eq 0) { return $false }
    foreach ($fname in $expectedFiles) {
        $fpath = Join-Path $TargetModelsDir $fname
        if (-not (Test-Path $fpath)) { return $false }
        $actual = (Get-FileHash -Path $fpath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $checksumMap[$fname]) { return $false }
    }
    return $true
}

function Invoke-Uninstall {
    param([string]$GameRoot, [string]$TargetModelsDir, [switch]$Purge)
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
    Write-Ok (T "uninstall_done")
}

function Install-ModFromZip {
    param([string]$ZipPath, [string]$GameRoot, [string]$WorkDir)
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
    param([string]$LocalPath, [string]$TargetModelsDir, [string]$WorkDir)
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

Write-Step (T "locating_game")
$resolvedGameDir = Find-Sts2GameDir -ExplicitDir $GameDir
Write-Ok (T "game_dir" @($resolvedGameDir))

if ($Uninstall) {
    Invoke-Uninstall -GameRoot $resolvedGameDir -TargetModelsDir $resolvedModelsDir -Purge:$PurgeData
    return
}

$normalizedRoles = @($Roles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })

$advRelease = $null
$advAsset = $null
$targetModVersion = $null
$expectedGameVer = "v0.114.0"

if (-not $LocalAdvisorZip) {
    Write-Step (T "checking_release")
    $advRelease = Get-GitHubRelease -Repo "YuuLuo/spire-advisor" -Tag $AdvisorTag
    $advAsset = $advRelease.assets | Where-Object { $_.name -match '^SpireAdvisor-v.*-STS2-.*\.zip$' } | Select-Object -First 1
    if (-not $advAsset) {
        throw "Could not find SpireAdvisor release zip asset in $($advRelease.tag_name)."
    }
    if ($advAsset.name -match 'SpireAdvisor-v([^-]+)-STS2-(v\d+\.\d+\.\d+)') {
        $targetModVersion = $Matches[1]
        $expectedGameVer = $Matches[2]
    } else {
        $targetModVersion = $advRelease.tag_name.TrimStart('v')
    }
} else {
    if (-not (Test-Path $LocalAdvisorZip)) { throw "LocalAdvisorZip not found: $LocalAdvisorZip" }
    $leaf = Split-Path -Leaf $LocalAdvisorZip
    if ($leaf -match 'SpireAdvisor-v([^-]+)-STS2-(v\d+\.\d+\.\d+)') {
        $targetModVersion = $Matches[1]
        $expectedGameVer = $Matches[2]
    }
}

Assert-GameVersion -GameRoot $resolvedGameDir -ExpectedVersion $expectedGameVer

$netRelease = $null
if ((-not ($normalizedRoles -contains "none")) -and (-not $LocalWeightsPath)) {
    $netRelease = Get-GitHubRelease -Repo "YuuLuo/spirenet" -Tag $WeightsTag
}

$modOk = Test-ModUpToDate -GameRoot $resolvedGameDir -ExpectedModVersion $targetModVersion
$weightsOk = if ($LocalWeightsPath) { $false } elseif ($normalizedRoles -contains "none") { $true } else {
    Test-WeightsUpToDate -TargetModelsDir $resolvedModelsDir -NormalizedRoles $normalizedRoles -NetRelease $netRelease
}

if ((-not $Force) -and $modOk -and $weightsOk) {
    if ($Yes) {
        Write-Ok (T "mod_up_to_date" @($targetModVersion))
        if (-not ($normalizedRoles -contains "none")) { Write-Ok (T "weights_up_to_date") }
        return
    }
    Write-Host ""
    Write-Host (T "already_installed" @($targetModVersion)) -ForegroundColor Green
    Write-Host (T "menu_1")
    Write-Host (T "menu_2")
    Write-Host (T "menu_3")
    $choice = (Read-Host (T "menu_prompt")).Trim()
    if (-not $choice) { $choice = "1" }
    switch ($choice) {
        "1" { Write-Ok (T "menu_keep"); return }
        "2" { $Force = $true }
        "3" { Invoke-Uninstall -GameRoot $resolvedGameDir -TargetModelsDir $resolvedModelsDir -Purge:$PurgeData; return }
        default { Write-Warn (T "menu_invalid"); return }
    }
}

$workDir = Join-Path $env:TEMP ("SpireAdvisorInstaller_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$cacheDir = Join-Path $env:TEMP "SpireAdvisorInstaller_Cache"
New-Item -ItemType Directory -Force -Path $workDir | Out-Null
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null

try {
    # 1. Install or skip Mod
    if ((-not $Force) -and $modOk) {
        Write-Ok (T "skip_mod_step" @($targetModVersion))
    } else {
        if ((Test-Path (Join-Path $resolvedGameDir "mods\SpireAdvisor")) -and (-not $Force)) {
            Write-Warn (T "repairing_mod")
        }
        $advisorZipPath = $LocalAdvisorZip
        if (-not $advisorZipPath) {
            $advSha = Find-Sha256InReleaseBody -Body $advRelease.body -FileName $advAsset.name
            $advisorZipPath = Join-Path $cacheDir $advAsset.name
            Write-Step "Downloading $($advAsset.name) ($($advRelease.tag_name))..."
            Invoke-DownloadWithVerify -Url $advAsset.browser_download_url -DestPath $advisorZipPath -ExpectedSha256 $advSha -MirrorPrefix $Mirror -ForceDownload:$Force
        }
        Write-Step "Installing SpireAdvisor mod..."
        Install-ModFromZip -ZipPath $advisorZipPath -GameRoot $resolvedGameDir -WorkDir $workDir
    }

    # 2. Install or skip Weights
    if ($normalizedRoles -contains "none") {
        Write-Warn "Skipping model weights installation (-Roles none)."
    } elseif ((-not $Force) -and $weightsOk) {
        Write-Ok (T "skip_weights_step")
    } elseif ($LocalWeightsPath) {
        Write-Step "Installing model weights from local path..."
        Install-WeightsFromLocal -LocalPath $LocalWeightsPath -TargetModelsDir $resolvedModelsDir -WorkDir $workDir
    } else {
        New-Item -ItemType Directory -Force -Path $resolvedModelsDir | Out-Null
        if ($normalizedRoles -contains "all") {
            $packAsset = $netRelease.assets | Where-Object { $_.name -match '^STS2-.*\.zip$' } | Select-Object -First 1
            if ($packAsset) {
                $packSha = Find-Sha256InReleaseBody -Body $netRelease.body -FileName $packAsset.name
                $packZipPath = Join-Path $cacheDir $packAsset.name
                Write-Step "Downloading all-role weights pack $($packAsset.name) ($($netRelease.tag_name))..."
                Invoke-DownloadWithVerify -Url $packAsset.browser_download_url -DestPath $packZipPath -ExpectedSha256 $packSha -MirrorPrefix $Mirror -ForceDownload:$Force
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
                Invoke-DownloadWithVerify -Url $roleAsset.browser_download_url -DestPath $destPt -ExpectedSha256 $roleSha -MirrorPrefix $Mirror -ForceDownload:$Force
            }
        }
    }

    Write-Host ""
    Write-Ok (T "install_done")
    Write-Host "    Mod path   : $(Join-Path $resolvedGameDir 'mods\SpireAdvisor')"
    Write-Host "    Models path: $resolvedModelsDir"
    Write-Host "    $(T 'next_step')"
} finally {
    if (Test-Path $workDir) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $workDir
    }
}
