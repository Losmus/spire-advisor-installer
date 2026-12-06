<#
.SYNOPSIS
    One-click release installer / updater / uninstaller for SpireAdvisor & SpireNet (Slay the Spire 2).
.DESCRIPTION
    Downloads official prebuilt releases from YuuLuo/spire-advisor and YuuLuo/spirenet
    with automatic multi-mirror failover, verifies SHA-256 checksums, validates the local
    Slay the Spire 2 game version, installs the mod into <gamedir>\mods\SpireAdvisor
    (preserving existing config & models), and places .pt weights into %LOCALAPPDATA%\SpireAdvisor\models\.
.EXAMPLE
    irm https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1 | iex
.EXAMPLE
    .\install.ps1 -roles ironclad,silent
.EXAMPLE
    .\install.ps1 -gamedir "G:\SteamLibrary\steamapps\common\Slay the Spire 2" -mirror "https://gh-proxy.com/"
.EXAMPLE
    .\install.ps1 -force
.EXAMPLE
    .\install.ps1 -uninstall
#>
[CmdletBinding()]
param(
    [string]$gamedir = "",
    [string]$modelsdir = "",
    [string[]]$roles = @("all"),
    [string]$advisortag = "latest",
    [string]$weightstag = "latest",
    [string]$mirror = "",
    [string]$localadvisorzip = "",
    [string]$localweightspath = "",
    [ValidateSet("", "zh", "en")]
    [string]$lang = "",
    [switch]$force,
    [switch]$skipversioncheck,
    [switch]$uninstall,
    [switch]$purgedata,
    [switch]$yes
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$BUILTIN_MIRRORS = @(
    "https://gh-proxy.com/",
    "https://v4.gh-proxy.org/",
    "https://ghfast.top/",
    "https://ghproxy.net/"
)

function Resolve-UiLang {
    param([string]$explicit_lang)
    if ($explicit_lang -eq "zh" -or $explicit_lang -eq "en") { return $explicit_lang }
    try {
        if ((Get-UICulture).TwoLetterISOLanguageName -eq "zh") { return "zh" }
    } catch {}
    return "en"
}

$UI_LANG = Resolve-UiLang -explicit_lang $lang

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
        try_mirror          = "直连失败，尝试内置镜像 {0} ..."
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
        try_mirror          = "Direct connection failed; trying built-in mirror {0} ..."
        install_done        = "SpireAdvisor & SpireNet installation complete!"
        next_step           = "Next step: Launch Slay the Spire 2 -> Settings -> Mods -> enable SpireAdvisor (restart once if first time)."
        uninstall_done      = "SpireAdvisor uninstalled."
    }
}

function T {
    param([string]$key, [object[]]$fmt_args = @())
    $tmpl = $MSG[$UI_LANG][$key]
    if ($fmt_args.Count -gt 0) { return ($tmpl -f $fmt_args) }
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
    param([string]$explicit_dir)
    if ($explicit_dir) {
        $d = $explicit_dir.TrimEnd('\', '/')
        if (-not (Test-Path $d)) {
            throw "Specified -gamedir does not exist: $d"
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

    if ($yes) {
        throw "Could not auto-detect Slay the Spire 2 directory. Pass -gamedir explicitly."
    }

    $inputDir = Read-Host (T "prompt_game_dir")
    $inputDir = $inputDir.Trim().Trim('"').TrimEnd('\', '/')
    if (-not $inputDir -or -not (Test-Path $inputDir)) {
        throw "Invalid game directory: $inputDir"
    }
    return $inputDir
}

function Format-DownloadUrl {
    param([string]$url, [string]$mirror_prefix)
    if (-not $mirror_prefix) { return $url }
    $prefix = $mirror_prefix.TrimEnd('/') + "/"
    return "$prefix$url"
}

function Get-CandidateMirrors {
    param([string]$explicit_mirror)
    if ($explicit_mirror) {
        return @($explicit_mirror)
    }
    $list = New-Object System.Collections.Generic.List[string]
    $list.Add("") # direct first
    foreach ($m in $BUILTIN_MIRRORS) { $list.Add($m) }
    return $list
}

function Get-GitHubRelease {
    param([string]$repo, [string]$tag, [string]$explicit_mirror)
    $endpoint = if ($tag -eq "latest" -or -not $tag) {
        "https://api.github.com/repos/$repo/releases/latest"
    } else {
        "https://api.github.com/repos/$repo/releases/tags/$tag"
    }
    $headers = @{
        "User-Agent" = "spire-advisor-installer"
        "Accept"     = "application/vnd.github+json"
    }
    $mirrors = Get-CandidateMirrors -explicit_mirror $explicit_mirror
    $lastErr = $null
    foreach ($m in $mirrors) {
        $u = Format-DownloadUrl -url $endpoint -mirror_prefix $m
        try {
            return Invoke-RestMethod -Uri $u -Headers $headers -TimeoutSec 20
        } catch {
            $lastErr = $_
            if ($m -eq "" -and $mirrors.Count -gt 1) {
                Write-Warn (T "try_mirror" @($mirrors[1]))
            }
        }
    }
    throw "Failed to fetch release info for $repo ($tag): $lastErr"
}

function Find-Sha256InReleaseBody {
    param([string]$body, [string]$filename)
    if (-not $body -or -not $filename) { return $null }
    $escaped = [regex]::Escape($filename)
    foreach ($line in ($body -split "`r?`n")) {
        if ($line -match $escaped) {
            if ($line -match '([0-9a-fA-F]{64})') {
                return $Matches[1].ToLowerInvariant()
            }
        }
    }
    return $null
}

function Get-PtChecksumsFromReleaseBody {
    param([string]$body)
    $map = @{}
    if (-not $body) { return $map }
    foreach ($line in ($body -split "`r?`n")) {
        if ($line -match '([0-9a-fA-F]{64})\s+([^\s`|]+\.pt)') {
            $map[$Matches[2]] = $Matches[1].ToLowerInvariant()
        } elseif ($line -match '([^\s`|]+\.pt).*?([0-9a-fA-F]{64})') {
            $map[$Matches[1]] = $Matches[2].ToLowerInvariant()
        }
    }
    return $map
}

function Invoke-SingleDownload {
    param([string]$final_url, [string]$dest_path)
    $curl = Get-Command "curl.exe" -ErrorAction SilentlyContinue
    if ($curl) {
        Write-Host "    Downloading: $final_url"
        & $curl.Source -L -C - --connect-timeout 15 --retry 2 --retry-delay 2 --ssl-no-revoke --fail --progress-bar -o $dest_path $final_url
        if ($LASTEXITCODE -ne 0) {
            Remove-Item -Force -ErrorAction SilentlyContinue $dest_path
            & $curl.Source -L --connect-timeout 15 --retry 2 --retry-delay 2 --ssl-no-revoke --fail --progress-bar -o $dest_path $final_url
            if ($LASTEXITCODE -ne 0) {
                return $false
            }
        }
        return $true
    } else {
        Write-Host "    Downloading (Invoke-WebRequest): $final_url"
        try {
            Invoke-WebRequest -Uri $final_url -OutFile $dest_path -TimeoutSec 300
            return $true
        } catch {
            return $false
        }
    }
}

function Invoke-DownloadWithVerify {
    param(
        [string]$url,
        [string]$dest_path,
        [string]$expected_sha256,
        [string]$explicit_mirror,
        [switch]$force_download
    )
    $parent = Split-Path -Parent $dest_path
    if (-not (Test-Path $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    if ((-not $force_download) -and (Test-Path $dest_path) -and $expected_sha256) {
        $existingHash = (Get-FileHash -Path $dest_path -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($existingHash -eq $expected_sha256) {
            Write-Ok "Cached file verified (SHA-256 match): $(Split-Path -Leaf $dest_path)"
            return
        }
    }

    if ($force_download -and (Test-Path $dest_path)) {
        Remove-Item -Force -ErrorAction SilentlyContinue $dest_path
    }

    $mirrors = Get-CandidateMirrors -explicit_mirror $explicit_mirror
    $downloaded = $false

    for ($i = 0; $i -lt $mirrors.Count; $i++) {
        $m = $mirrors[$i]
        $finalUrl = Format-DownloadUrl -url $url -mirror_prefix $m
        if (Invoke-SingleDownload -final_url $finalUrl -dest_path $dest_path) {
            if ($expected_sha256) {
                $actual = (Get-FileHash -Path $dest_path -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($actual -eq $expected_sha256) {
                    Write-Ok "SHA-256 verified: $actual"
                    $downloaded = $true
                    break
                }
                Write-Warn "SHA-256 mismatch from $finalUrl (expected $expected_sha256, got $actual); discarding."
                Remove-Item -Force -ErrorAction SilentlyContinue $dest_path
            } else {
                Write-Warn "No SHA-256 found in release notes for $(Split-Path -Leaf $dest_path); skipped hash check."
                $downloaded = $true
                break
            }
        }
        if ($i + 1 -lt $mirrors.Count) {
            Write-Warn (T "try_mirror" @($mirrors[$i + 1]))
        }
    }

    if (-not $downloaded) {
        throw "Failed to download $(Split-Path -Leaf $dest_path) from direct and all built-in mirrors."
    }
}

function Assert-GameVersion {
    param([string]$game_root, [string]$expected_version)
    if ($skipversioncheck) {
        Write-Warn "Skipping game version check (-skipversioncheck)."
        return
    }
    $releaseInfoPath = Join-Path $game_root "release_info.json"
    if (-not (Test-Path $releaseInfoPath)) {
        throw "Missing release_info.json in $game_root. Cannot verify game version (use -skipversioncheck to bypass)."
    }
    $info = Get-Content -Path $releaseInfoPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($info.version -ne $expected_version) {
        throw "Game version mismatch! Found '$($info.version)' in release_info.json, expected '$expected_version'. Use -skipversioncheck to force."
    }
    Write-Ok "Game version verified: $($info.version) (commit $($info.commit))"
}

function Test-ModUpToDate {
    param([string]$game_root, [string]$expected_mod_version)
    $modDir = Join-Path $game_root "mods\SpireAdvisor"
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
    if (-not $expected_mod_version) { return $true }
    try {
        $manifest = Get-Content -Path (Join-Path $modDir "SpireAdvisor.json") -Raw -Encoding UTF8 | ConvertFrom-Json
        $localVer = ([string]$manifest.version).Trim().TrimStart('v')
        $targetVer = $expected_mod_version.Trim().TrimStart('v')
        return ($localVer -eq $targetVer)
    } catch {
        return $false
    }
}

function Test-WeightsUpToDate {
    param(
        [string]$target_models_dir,
        [string[]]$normalized_roles,
        [object]$net_release
    )
    if ($normalized_roles -contains "none") { return $true }
    if (-not (Test-Path $target_models_dir)) { return $false }

    $checksumMap = Get-PtChecksumsFromReleaseBody -body $net_release.body
    if ($checksumMap.Count -eq 0) { return $false }

    $expectedFiles = New-Object System.Collections.Generic.List[string]
    if ($normalized_roles -contains "all") {
        foreach ($k in $checksumMap.Keys) { $expectedFiles.Add($k) }
    } else {
        foreach ($role in $normalized_roles) {
            $prefix = $role.ToUpperInvariant() + "-"
            $matched = $checksumMap.Keys | Where-Object { $_ -like "$prefix*" } | Select-Object -First 1
            if (-not $matched) { return $false }
            $expectedFiles.Add($matched)
        }
    }

    if ($expectedFiles.Count -eq 0) { return $false }
    foreach ($fname in $expectedFiles) {
        $fpath = Join-Path $target_models_dir $fname
        if (-not (Test-Path $fpath)) { return $false }
        $actual = (Get-FileHash -Path $fpath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $checksumMap[$fname]) { return $false }
    }
    return $true
}

function Invoke-Uninstall {
    param([string]$game_root, [string]$target_models_dir, [switch]$purge)
    $modTarget = Join-Path $game_root "mods\SpireAdvisor"
    if (Test-Path $modTarget) {
        Remove-Item -Recurse -Force $modTarget
        Write-Ok "Removed mod directory: $modTarget"
    } else {
        Write-Warn "Mod directory not found (already removed): $modTarget"
    }

    if ($purge) {
        $appDataDir = Split-Path -Parent $target_models_dir
        if (Test-Path $appDataDir) {
            Remove-Item -Recurse -Force $appDataDir
            Write-Ok "Purged data directory: $appDataDir"
        }
    } else {
        Write-Host "    Kept models & config in $(Split-Path -Parent $target_models_dir) (pass -purgedata to remove)."
    }
    Write-Ok (T "uninstall_done")
}

function Install-ModFromZip {
    param([string]$zip_path, [string]$game_root, [string]$work_dir)
    $extractDir = Join-Path $work_dir "advisor_extract"
    if (Test-Path $extractDir) { Remove-Item -Recurse -Force $extractDir }
    Expand-Archive -Path $zip_path -DestinationPath $extractDir -Force

    $dllFile = Get-ChildItem -Path $extractDir -Recurse -Filter "SpireAdvisor.dll" | Select-Object -First 1
    if (-not $dllFile) {
        throw "Invalid SpireAdvisor archive: SpireAdvisor.dll not found inside $zip_path"
    }
    $sourceModDir = $dllFile.DirectoryName
    if (-not (Test-Path (Join-Path $sourceModDir "SpireAdvisor.json"))) {
        throw "Invalid SpireAdvisor archive: SpireAdvisor.json missing next to SpireAdvisor.dll"
    }

    $modsRoot = Join-Path $game_root "mods"
    if (-not (Test-Path $modsRoot)) { New-Item -ItemType Directory -Force -Path $modsRoot | Out-Null }
    $targetModDir = Join-Path $modsRoot "SpireAdvisor"

    $backupDir = Join-Path $work_dir "mod_backup"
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
    param([string]$local_path, [string]$target_models_dir, [string]$work_dir)
    if (-not (Test-Path $local_path)) {
        throw "Local weights path not found: $local_path"
    }
    New-Item -ItemType Directory -Force -Path $target_models_dir | Out-Null

    $item = Get-Item $local_path
    if ($item.PSIsContainer) {
        $pts = Get-ChildItem -Path $local_path -Filter "*.pt"
        if (-not $pts) { throw "No .pt files found in $local_path" }
        foreach ($pt in $pts) {
            Copy-Item -Force $pt.FullName (Join-Path $target_models_dir $pt.Name)
            Write-Ok "Copied $($pt.Name)"
        }
    } elseif ($item.Extension -eq ".zip") {
        $wExtract = Join-Path $work_dir "weights_extract"
        if (Test-Path $wExtract) { Remove-Item -Recurse -Force $wExtract }
        Expand-Archive -Path $local_path -DestinationPath $wExtract -Force
        $pts = Get-ChildItem -Path $wExtract -Recurse -Filter "*.pt"
        if (-not $pts) { throw "No .pt files found inside $local_path" }
        foreach ($pt in $pts) {
            Copy-Item -Force $pt.FullName (Join-Path $target_models_dir $pt.Name)
            Write-Ok "Installed $($pt.Name)"
        }
    } elseif ($item.Extension -eq ".pt") {
        Copy-Item -Force $item.FullName (Join-Path $target_models_dir $item.Name)
        Write-Ok "Copied $($item.Name)"
    } else {
        throw "Unsupported -localweightspath format (expected .zip, .pt, or folder): $local_path"
    }
}

# ==================== Main ====================
$resolvedModelsDir = if ($modelsdir) { $modelsdir } else { Join-Path $env:LOCALAPPDATA "SpireAdvisor\models" }

Write-Step (T "locating_game")
$resolvedGameDir = Find-Sts2GameDir -explicit_dir $gamedir
Write-Ok (T "game_dir" @($resolvedGameDir))

if ($uninstall) {
    Invoke-Uninstall -game_root $resolvedGameDir -target_models_dir $resolvedModelsDir -purge:$purgedata
    return
}

$normalizedRoles = @($roles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })

$advRelease = $null
$advAsset = $null
$targetModVersion = $null
$expectedGameVer = "v0.114.0"

if (-not $localadvisorzip) {
    Write-Step (T "checking_release")
    $advRelease = Get-GitHubRelease -repo "YuuLuo/spire-advisor" -tag $advisortag -explicit_mirror $mirror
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
    if (-not (Test-Path $localadvisorzip)) { throw "localadvisorzip not found: $localadvisorzip" }
    $leaf = Split-Path -Leaf $localadvisorzip
    if ($leaf -match 'SpireAdvisor-v([^-]+)-STS2-(v\d+\.\d+\.\d+)') {
        $targetModVersion = $Matches[1]
        $expectedGameVer = $Matches[2]
    }
}

Assert-GameVersion -game_root $resolvedGameDir -expected_version $expectedGameVer

$netRelease = $null
if ((-not ($normalizedRoles -contains "none")) -and (-not $localweightspath)) {
    $netRelease = Get-GitHubRelease -repo "YuuLuo/spirenet" -tag $weightstag -explicit_mirror $mirror
}

$modOk = Test-ModUpToDate -game_root $resolvedGameDir -expected_mod_version $targetModVersion
$weightsOk = if ($localweightspath) { $false } elseif ($normalizedRoles -contains "none") { $true } else {
    Test-WeightsUpToDate -target_models_dir $resolvedModelsDir -normalized_roles $normalizedRoles -net_release $netRelease
}

if ((-not $force) -and $modOk -and $weightsOk) {
    if ($yes) {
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
        "2" { $force = $true }
        "3" { Invoke-Uninstall -game_root $resolvedGameDir -target_models_dir $resolvedModelsDir -purge:$purgedata; return }
        default { Write-Warn (T "menu_invalid"); return }
    }
}

$workDir = Join-Path $env:TEMP ("SpireAdvisorInstaller_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$cacheDir = Join-Path $env:TEMP "SpireAdvisorInstaller_Cache"
New-Item -ItemType Directory -Force -Path $workDir | Out-Null
New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null

try {
    # 1. Install or skip Mod
    if ((-not $force) -and $modOk) {
        Write-Ok (T "skip_mod_step" @($targetModVersion))
    } else {
        if ((Test-Path (Join-Path $resolvedGameDir "mods\SpireAdvisor")) -and (-not $force)) {
            Write-Warn (T "repairing_mod")
        }
        $advisorZipPath = $localadvisorzip
        if (-not $advisorZipPath) {
            $advSha = Find-Sha256InReleaseBody -body $advRelease.body -filename $advAsset.name
            $advisorZipPath = Join-Path $cacheDir $advAsset.name
            Write-Step "Downloading $($advAsset.name) ($($advRelease.tag_name))..."
            Invoke-DownloadWithVerify -url $advAsset.browser_download_url -dest_path $advisorZipPath -expected_sha256 $advSha -explicit_mirror $mirror -force_download:$force
        }
        Write-Step "Installing SpireAdvisor mod..."
        Install-ModFromZip -zip_path $advisorZipPath -game_root $resolvedGameDir -work_dir $workDir
    }

    # 2. Install or skip Weights
    if ($normalizedRoles -contains "none") {
        Write-Warn "Skipping model weights installation (-roles none)."
    } elseif ((-not $force) -and $weightsOk) {
        Write-Ok (T "skip_weights_step")
    } elseif ($localweightspath) {
        Write-Step "Installing model weights from local path..."
        Install-WeightsFromLocal -local_path $localweightspath -target_models_dir $resolvedModelsDir -work_dir $workDir
    } else {
        New-Item -ItemType Directory -Force -Path $resolvedModelsDir | Out-Null
        if ($normalizedRoles -contains "all") {
            $packAsset = $netRelease.assets | Where-Object { $_.name -match '^STS2-.*\.zip$' } | Select-Object -First 1
            if ($packAsset) {
                $packSha = Find-Sha256InReleaseBody -body $netRelease.body -filename $packAsset.name
                $packZipPath = Join-Path $cacheDir $packAsset.name
                Write-Step "Downloading all-role weights pack $($packAsset.name) ($($netRelease.tag_name))..."
                Invoke-DownloadWithVerify -url $packAsset.browser_download_url -dest_path $packZipPath -expected_sha256 $packSha -explicit_mirror $mirror -force_download:$force
                Install-WeightsFromLocal -local_path $packZipPath -target_models_dir $resolvedModelsDir -work_dir $workDir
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
                $roleSha = Find-Sha256InReleaseBody -body $netRelease.body -filename $roleAsset.name
                $destPt = Join-Path $resolvedModelsDir $roleAsset.name
                Write-Step "Downloading $role weights ($($roleAsset.name))..."
                Invoke-DownloadWithVerify -url $roleAsset.browser_download_url -dest_path $destPt -expected_sha256 $roleSha -explicit_mirror $mirror -force_download:$force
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
