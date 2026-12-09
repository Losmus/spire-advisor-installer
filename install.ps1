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
$SCRIPT_SELF_PATH = $PSCommandPath
$SCRIPT_SELF_TEXT = if ($MyInvocation.MyCommand) { $MyInvocation.MyCommand.Definition } else { "" }

$BUILTIN_MIRRORS = @(
    "https://gh-proxy.com/",
    "https://v4.gh-proxy.org/",
    "https://ghfast.top/",
    "https://ghproxy.net/"
)

$HF_WEIGHTS_MIRRORS = @(
    "https://hf-mirror.com/Losmus/spirenet-sts2/resolve/main",
    "https://huggingface.co/Losmus/spirenet-sts2/resolve/main"
)

$CHECKSUMS_RAW_URL = "https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/checksums.json"
$CHECKSUMS_SIG_RAW_URL = "https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/checksums.json.sig"
# Set to RSAKeyValue XML from `.github/scripts/keygen.py` once CHECKSUMS_SIGNING_KEY is configured.
$CHECKSUMS_PUBLIC_KEY_XML = "<RSAKeyValue><Modulus>4mRydknI8rZo2p8KcRqbqtsINcBmwQn5NkgrBIzsAV5UbaSX0O8KWRDJch/EUoOsiJxqPLeOmGxqu0Q+7nrDchXxKZEl28FFyJsrc11dEMJUAD76v4kWfalL3yXWtdjPHOusY2LsIfTShCLSrDpdZbOqyFAusEpFncfhBpuGPdun/+fCESX3w6Xw2lzFMWeMjmsfVJN4dtbeLgdeFa5XxBQ4C3eqdPiyYltHdgvQjHccLckCcTSiK1LbF8BXJXgV5aRWYD9P+70kgOKJCfrTXCHJd7K1t6pa/VZeG7amlrI6JIOaNhcJ42YDl4HZgMaDf3dL5tHPATEZrvwhwibKHQ==</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"
$ALLOWED_ASSET_NAME_REGEX = '^[A-Za-z0-9._-]+$'
$ALLOWED_DOWNLOAD_URL_REGEX = '^https://github\.com/(YuuLuo|Losmus)/'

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
        locating_game       = "\u6b63\u5728\u5b9a\u4f4d\u300a\u6740\u622e\u5c16\u58542\u300b\u5b89\u88c5\u76ee\u5f55..."
        game_dir            = "\u6e38\u620f\u76ee\u5f55: {0}"
        prompt_game_dir     = "\u672a\u80fd\u81ea\u52a8\u68c0\u6d4b\u5230\u300a\u6740\u622e\u5c16\u58542\u300b\uff0c\u8bf7\u8f93\u5165\u6e38\u620f\u76ee\u5f55\u8def\u5f84\uff08\u4f8b\u5982 G:\SteamLibrary\steamapps\common\Slay the Spire 2\uff09"
        checking_release    = "\u6b63\u5728\u68c0\u67e5\u6700\u65b0\u7248\u672c\u4fe1\u606f..."
        mod_up_to_date      = "Mod \u5df2\u662f\u6700\u65b0\u7248\u672c (v{0}) \u4e14\u6587\u4ef6\u5b8c\u6574\u3002"
        weights_up_to_date  = "\u6a21\u578b\u6743\u91cd\u5df2\u662f\u6700\u65b0\u4e14 SHA-256 \u6821\u9a8c\u5b8c\u6574\u3002"
        already_installed   = "\u68c0\u6d4b\u5230 SpireAdvisor (v{0}) \u53ca\u6a21\u578b\u6743\u91cd\u5747\u5df2\u5b89\u88c5\u4e14\u662f\u6700\u65b0\u7248\uff1a"
        menu_1              = "  [1] \u4fdd\u6301\u73b0\u72b6\u5e76\u9000\u51fa\uff08\u63a8\u8350\uff0c\u76f4\u63a5\u6309\u56de\u8f66\u5373\u53ef\uff09"
        menu_2                = "  [2] \u5f3a\u5236\u91cd\u65b0\u5b89\u88c5 / \u4fee\u590d\uff08\u5982\u9047\u5f02\u5e38\u6216\u95ea\u9000\u53ef\u9009\u6b64\u9879\uff09"
        menu_3                = "  [3] \u79fb\u52a8\u6a21\u578b\u76ee\u5f55\uff08\u8fc1\u79fb\u5230\u7528\u6237\u76ee\u5f55 / \u6e38\u620f\u76ee\u5f55 / \u81ea\u5b9a\u4e49\u76ee\u5f55\uff09"
        menu_4                = "  [4] \u4ec5\u5378\u8f7d\u6a21\u578b\uff08\u4fdd\u7559\u6e38\u620f Mod\uff09"
        menu_5                = "  [5] \u5378\u8f7d SpireAdvisor"
        menu_prompt           = "\u8bf7\u8f93\u5165\u9009\u9879 [1-5\uff0c\u9ed8\u8ba4 1]"
        menu_keep           = "\u5df2\u4fdd\u6301\u73b0\u72b6\uff0c\u672a\u505a\u6539\u52a8\u3002"
        menu_invalid        = "\u65e0\u6548\u9009\u9879\uff0c\u5df2\u9000\u51fa\u3002"
        repairing_mod       = "\u68c0\u6d4b\u5230\u672c\u5730 Mod \u6587\u4ef6\u4e0d\u5b8c\u6574\u6216\u7248\u672c\u8fc7\u65e7\uff0c\u5c06\u81ea\u52a8\u4fee\u590d/\u5347\u7ea7..."
        skip_mod_step       = "\u8df3\u8fc7 Mod \u8986\u76d6\uff08\u5df2\u662f\u6700\u65b0 v{0}\uff09\u3002"
        skip_weights_step   = "\u8df3\u8fc7\u6743\u91cd\u4e0b\u8f7d\uff08\u672c\u5730 .pt \u5747\u5df2\u901a\u8fc7\u6821\u9a8c\uff09\u3002"
        try_mirror          = "\u76f4\u8fde\u5931\u8d25\uff0c\u5c1d\u8bd5\u5185\u7f6e\u955c\u50cf {0} ..."
        install_done        = "SpireAdvisor & SpireNet \u5b89\u88c5\u5b8c\u6210\uff01"
        next_step           = "\u4e0b\u4e00\u6b65\uff1a\u542f\u52a8\u300a\u6740\u622e\u5c16\u58542\u300b-> \u8bbe\u7f6e -> Mods -> \u52fe\u9009\u542f\u7528 SpireAdvisor\uff08\u9996\u6b21\u542f\u7528\u6309\u63d0\u793a\u91cd\u542f\u4e00\u6b21\uff09\u3002"
        uninstall_done      = "SpireAdvisor \u5df2\u5378\u8f7d\u3002"
        no_write_perm       = "\u76ee\u5f55\u65e0\u5199\u5165\u6743\u9650: {0}"
        hint_gamedir_perm   = "\u63d0\u793a\uff1a\u5982\u679c\u6e38\u620f\u4f4d\u4e8e Program Files \u7b49\u53d7\u4fdd\u62a4\u76ee\u5f55\uff0c\u8bf7\u53f3\u952e\u4ee5\u7ba1\u7406\u5458\u8eab\u4efd\u8fd0\u884c PowerShell\uff0c\u6216\u5c06\u6e38\u620f\u79fb\u81f3\u975e\u7cfb\u7edf\u76d8 Steam \u5e93\uff1b\u82e5\u88ab\u5b89\u5168\u8f6f\u4ef6\u62e6\u622a\uff0c\u8bf7\u6682\u65f6\u653e\u884c\u3002"
        hint_modelsdir_perm = "\u63d0\u793a\uff1a\u8bf7\u68c0\u67e5\u5b89\u5168\u8f6f\u4ef6\uff08\u5982\u53d7\u63a7\u6587\u4ef6\u5939\u8bbf\u95ee\uff09\u6216\u76ee\u5f55\u6240\u6709\u8005\u6743\u9650\uff0c\u4e5f\u53ef\u901a\u8fc7 -modelsdir \u6307\u5b9a\u5176\u4ed6\u53ef\u5199\u76ee\u5f55\uff08\u4f8b\u5982 D:\SpireAdvisor\models\uff09\u3002"
        models_dir_title    = "\u8bf7\u9009\u62e9\u6a21\u578b\u6743\u91cd (.pt) \u5b89\u88c5\u76ee\u5f55\uff1a"
        models_dir_1        = "  [1] \u9ed8\u8ba4\u7528\u6237\u76ee\u5f55\uff08\u63a8\u8350\uff0c\u76f4\u63a5\u6309\u56de\u8f66\u5373\u53ef\uff09: {0}"
        models_dir_2        = "  [2] \u6e38\u620f Mod \u76ee\u5f55\u5185: {0}"
        models_dir_3        = "  [3] \u81ea\u5b9a\u4e49\u76ee\u5f55\uff08\u624b\u52a8\u8f93\u5165\u6216\u62d6\u5165\u6587\u4ef6\u5939\uff09"
        models_dir_prompt   = "\u8bf7\u8f93\u5165\u9009\u9879 [1-3\uff0c\u9ed8\u8ba4 1]"
        models_dir_input    = "\u8bf7\u8f93\u5165\u6216\u62d6\u5165\u6a21\u578b\u5b89\u88c5\u76ee\u5f55\u8def\u5f84"
        models_dir_empty      = "\u672a\u8f93\u5165\u6709\u6548\u7684\u6a21\u578b\u76ee\u5f55\u8def\u5f84\u3002"
        models_dir_invalid    = "\u65e0\u6548\u7684\u6a21\u578b\u76ee\u5f55\u9009\u9879: {0}"
        move_target_title     = "\u8bf7\u9009\u62e9\u6a21\u578b\u79fb\u52a8\u7684\u76ee\u6807\u76ee\u5f55\uff1a"
        move_same_dir         = "\u76ee\u6807\u76ee\u5f55\u4e0e\u5f53\u524d\u76ee\u5f55\u76f8\u540c\uff0c\u65e0\u9700\u79fb\u52a8\u3002"
        move_no_models        = "\u5728\u76ee\u5f55\u4e2d\u672a\u627e\u5230 .pt \u6a21\u578b\u6587\u4ef6: {0}"
        move_done             = "\u5df2\u79fb\u52a8 {0} \u4e2a\u6a21\u578b\u6587\u4ef6: {1} -> {2}"
        found_existing_models = "\u68c0\u6d4b\u5230 {0} \u5df2\u6709 {1} \u4e2a\u6a21\u578b\u6587\u4ef6\uff0c\u662f\u5426\u76f4\u63a5\u79fb\u52a8\u5230 {2}\uff08\u8df3\u8fc7\u91cd\u65b0\u4e0b\u8f7d\uff09\uff1f[Y/n]"
        models_not_found      = "\u672a\u5728 {0} \u627e\u5230\u53ef\u5378\u8f7d\u7684\u6a21\u578b\u6587\u4ef6\u3002"
        uninstall_models_done = "\u5df2\u5378\u8f7d {0} \u4e2a\u6a21\u578b\u6587\u4ef6\uff08\u76ee\u5f55: {1}\uff09\uff0c\u6e38\u620f Mod \u5df2\u4fdd\u7559\u3002"
        ask_elevate           = "\u662f\u5426\u5c1d\u8bd5\u4ee5\u7ba1\u7406\u5458\u8eab\u4efd\u91cd\u65b0\u8fd0\u884c\u5b89\u88c5\u7a0b\u5e8f\uff1f[Y/n]"
        elevate_running       = "\u6b63\u5728\u8bf7\u6c42\u7ba1\u7406\u5458\u6743\u9650\u5e76\u5728\u65b0\u7a97\u53e3\u4e2d\u7ee7\u7eed\u5b89\u88c5..."
        elevate_done          = "\u7ba1\u7406\u5458\u5b89\u88c5\u7a97\u53e3\u5df2\u7ed3\u675f\u3002"
        elevate_cancel        = "\u5df2\u53d6\u6d88\u7ba1\u7406\u5458\u6743\u9650\u7533\u8bf7\u3002"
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
        menu_3              = "  [3] Move models directory (to user dir / game dir / custom dir)"
        menu_4              = "  [4] Uninstall models only (keep game mod)"
        menu_5              = "  [5] Uninstall SpireAdvisor"
        menu_prompt         = "Choose an option [1-5, default 1]"
        menu_keep           = "Kept existing installation without changes."
        menu_invalid        = "Invalid choice, exiting."
        repairing_mod       = "Detected incomplete or outdated local mod files; repairing/upgrading..."
        skip_mod_step       = "Skipped mod reinstall (already on v{0})."
        skip_weights_step   = "Skipped weights download (all local .pt files verified)."
        try_mirror          = "Direct connection failed; trying built-in mirror {0} ..."
        install_done        = "SpireAdvisor & SpireNet installation complete!"
        next_step           = "Next step: Launch Slay the Spire 2 -> Settings -> Mods -> enable SpireAdvisor (restart once if first time)."
        uninstall_done      = "SpireAdvisor uninstalled."
        no_write_perm       = "No write permission for directory: {0}"
        hint_gamedir_perm   = "Hint: If the game is in a protected folder like Program Files, run PowerShell as Administrator or move the game to another Steam library; if blocked by antivirus/Controlled Folder Access, allow PowerShell."
        hint_modelsdir_perm = "Hint: Check antivirus/Controlled Folder Access or folder ownership, or pass -modelsdir to specify another writable path (e.g. D:\SpireAdvisor\models)."
        models_dir_title    = "Choose installation directory for model weights (.pt):"
        models_dir_1        = "  [1] Default user directory (recommended, press Enter): {0}"
        models_dir_2        = "  [2] Inside game mod folder: {0}"
        models_dir_3        = "  [3] Custom directory (type or drag-and-drop folder)"
        models_dir_prompt   = "Choose an option [1-3, default 1]"
        models_dir_input    = "Enter or drag-and-drop models directory path"
        models_dir_empty    = "No valid models directory path entered."
        models_dir_invalid  = "Invalid models directory option: {0}"
        move_target_title     = "Choose target directory to move model weights (.pt) to:"
        move_same_dir         = "Target directory is the same as the current directory; nothing to move."
        move_no_models        = "No .pt model files found in: {0}"
        move_done             = "Moved {0} model file(s): {1} -> {2}"
        found_existing_models = "Found {1} existing model file(s) in {0}. Move them to {2} (skip re-download)? [Y/n]"
        models_not_found      = "No model files found to uninstall in: {0}"
        uninstall_models_done = "Uninstalled {0} model file(s) from {1} (game mod kept)."
        ask_elevate           = "Try re-running the installer as Administrator (UAC)? [Y/n]"
        elevate_running       = "Requesting Administrator privileges in a new window..."
        elevate_done          = "Elevated installer window finished."
        elevate_cancel        = "Administrator elevation canceled."
    }
}

foreach ($k in @($MSG.zh.Keys)) {
    $MSG.zh[$k] = [regex]::Replace($MSG.zh[$k], '\\u([0-9a-fA-F]{4})', {
        param($m)
        [char][int]("0x" + $m.Groups[1].Value)
    })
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
                if ($libPath -and (Test-Path -LiteralPath $libPath) -and -not $libs.Contains($libPath)) {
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
        if (-not (Test-Path -LiteralPath $d)) {
            throw "Specified -gamedir does not exist: $d"
        }
        return $d
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($lib in (Get-SteamLibraryPaths)) {
        $candidates.Add([System.IO.Path]::Combine($lib, "steamapps\common\Slay the Spire 2"))
    }
    $candidates.Add("C:\Program Files (x86)\Steam\steamapps\common\Slay the Spire 2")
    $candidates.Add("C:\Program Files\Steam\steamapps\common\Slay the Spire 2")

    foreach ($c in $candidates) {
        if ((Test-Path -LiteralPath ([System.IO.Path]::Combine($c, "SlayTheSpire2.exe"))) -or (Test-Path -LiteralPath ([System.IO.Path]::Combine($c, "release_info.json")))) {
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

function Assert-SafeAssetName {
    param([string]$name)
    if ([string]::IsNullOrWhiteSpace($name) -or $name -eq "." -or $name -eq ".." -or ($name -notmatch $ALLOWED_ASSET_NAME_REGEX)) {
        throw "Unsafe asset filename rejected: '$name'"
    }
    return $name
}

function Assert-TrustedDownloadUrl {
    param([string]$url)
    if ([string]::IsNullOrWhiteSpace($url) -or ($url -notmatch $ALLOWED_DOWNLOAD_URL_REGEX)) {
        throw "Untrusted download URL rejected: '$url'"
    }
    return $url
}

function Test-ChecksumsSignature {
    param([string]$json_path, [string]$sig_path, [string]$pub_key_xml)
    if (-not $pub_key_xml -or -not (Test-Path -LiteralPath $json_path) -or -not (Test-Path -LiteralPath $sig_path)) {
        return $false
    }
    $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
    try {
        $rsa.FromXmlString($pub_key_xml)
        $dataBytes = [System.IO.File]::ReadAllBytes($json_path)
        $sigBytes = [System.IO.File]::ReadAllBytes($sig_path)
        $sha256Oid = [System.Security.Cryptography.CryptoConfig]::MapNameToOID("SHA256")
        return $rsa.VerifyData($dataBytes, $sha256Oid, $sigBytes)
    } catch {
        return $false
    } finally {
        $rsa.Dispose()
    }
}

function Invoke-RawFetchBytes {
    param([string]$url, [string]$dest_path, [int]$timeout_sec = 8)
    try {
        Invoke-WebRequest -Uri $url -OutFile $dest_path -TimeoutSec $timeout_sec -UseBasicParsing -ErrorAction Stop | Out-Null
        return (Test-Path -LiteralPath $dest_path) -and ((Get-Item -LiteralPath $dest_path).Length -gt 0)
    } catch {
        Remove-Item -Force -ErrorAction SilentlyContinue $dest_path
        return $false
    }
}

function Get-VerifiedChecksumsManifest {
    param([string]$explicit_mirror)
    if ([string]::IsNullOrWhiteSpace($CHECKSUMS_PUBLIC_KEY_XML)) {
        return $null
    }
    $tmpDir = Join-Path $env:TEMP ("SpireAdvisorManifest_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
    try {
        $jsonPath = Join-Path $tmpDir "checksums.json"
        $sigPath = Join-Path $tmpDir "checksums.json.sig"
        $mirrors = Get-CandidateMirrors -explicit_mirror $explicit_mirror
        $anyJsonFetched = $false
        foreach ($m in $mirrors) {
            $jUrl = Format-DownloadUrl -url $CHECKSUMS_RAW_URL -mirror_prefix $m
            $sUrl = Format-DownloadUrl -url $CHECKSUMS_SIG_RAW_URL -mirror_prefix $m
            Remove-Item -Force -ErrorAction SilentlyContinue $jsonPath, $sigPath
            if (Invoke-RawFetchBytes -url $jUrl -dest_path $jsonPath -timeout_sec 8) {
                $anyJsonFetched = $true
                if (Invoke-RawFetchBytes -url $sUrl -dest_path $sigPath -timeout_sec 8) {
                    if (Test-ChecksumsSignature -json_path $jsonPath -sig_path $sigPath -pub_key_xml $CHECKSUMS_PUBLIC_KEY_XML) {
                        $rawJson = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8
                        return ($rawJson | ConvertFrom-Json)
                    }
                    Write-Warn "Checksums signature verification failed from $jUrl; trying next source."
                }
            }
        }
        if ($anyJsonFetched) {
            throw "SECURITY ERROR: checksums.json was fetched but signature verification failed across all sources."
        }
        return $null
    } finally {
        if (Test-Path -LiteralPath $tmpDir) {
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $tmpDir
        }
    }
}

function Convert-ManifestToRelease {
    param($manifest, [string]$repo, [string]$tag)
    if ($null -eq $manifest -or $null -eq $manifest.repos) { return $null }
    $repoProp = $manifest.repos.PSObject.Properties[$repo]
    if ($null -eq $repoProp) { return $null }
    $repoObj = $repoProp.Value
    $resolvedTag = if (-not $tag -or $tag -eq "latest") { [string]$repoObj.latest } else { $tag }
    if (-not $resolvedTag -or $null -eq $repoObj.releases) { return $null }
    $relProp = $repoObj.releases.PSObject.Properties[$resolvedTag]
    if ($null -eq $relProp) { return $null }
    $relObj = $relProp.Value
    if ($null -eq $relObj.assets) { return $null }

    $assetList = New-Object System.Collections.Generic.List[object]
    $bodyLines = New-Object System.Collections.Generic.List[string]
    foreach ($ap in $relObj.assets.PSObject.Properties) {
        $aName = Assert-SafeAssetName -name ([string]$ap.Name)
        $aUrl = Assert-TrustedDownloadUrl -url ([string]$ap.Value.url)
        $aSha = [string]$ap.Value.sha256
        if (-not ($aSha -match '^[0-9a-fA-F]{64}$')) {
            throw "Invalid SHA-256 in signed manifest for $repo ($resolvedTag) asset $aName"
        }
        $aShaLower = $aSha.ToLowerInvariant()
        $assetList.Add([PSCustomObject]@{
            name                 = $aName
            browser_download_url = $aUrl
            sha256               = $aShaLower
        })
        $bodyLines.Add("$aShaLower  $aName")
    }
    return [PSCustomObject]@{
        tag_name = $resolvedTag
        assets   = $assetList.ToArray()
        body     = ($bodyLines -join "`n")
    }
}

function Get-GitHubRelease {
    param([string]$repo, [string]$tag, $manifest = $null)
    if ($null -ne $manifest) {
        $fromManifest = Convert-ManifestToRelease -manifest $manifest -repo $repo -tag $tag
        if ($null -ne $fromManifest) {
            return $fromManifest
        }
    }
    $endpoint = if ($tag -eq "latest" -or -not $tag) {
        "https://api.github.com/repos/$repo/releases/latest"
    } else {
        "https://api.github.com/repos/$repo/releases/tags/$tag"
    }
    $headers = @{
        "User-Agent" = "spire-advisor-installer"
        "Accept"     = "application/vnd.github+json"
    }
    try {
        return Invoke-RestMethod -Uri $endpoint -Headers $headers -TimeoutSec 8
    } catch {
        throw "Failed to fetch release info directly from api.github.com for $repo ($tag): $_"
    }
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
        & $curl.Source -L -C - --connect-timeout 15 --retry 2 --retry-delay 2 --fail --progress-bar -o $dest_path $final_url
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        Remove-Item -Force -ErrorAction SilentlyContinue $dest_path
        & $curl.Source -L --connect-timeout 15 --retry 2 --retry-delay 2 --fail --progress-bar -o $dest_path $final_url
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        if ($LASTEXITCODE -in @(35, 60)) {
            Write-Warn "SSL check failed (curl exit $LASTEXITCODE); retrying with --ssl-no-revoke..."
            Remove-Item -Force -ErrorAction SilentlyContinue $dest_path
            & $curl.Source -L --connect-timeout 15 --retry 2 --retry-delay 2 --ssl-no-revoke --fail --progress-bar -o $dest_path $final_url
            if ($LASTEXITCODE -eq 0) {
                return $true
            }
        }
        return $false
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
        [string[]]$preferred_urls = @(),
        [switch]$force_download
    )
    [void](Assert-TrustedDownloadUrl -url $url)
    if (-not $expected_sha256 -or ($expected_sha256 -notmatch '^[0-9a-fA-F]{64}$')) {
        throw "Refusing to download $(Split-Path -Leaf $dest_path): missing or invalid expected SHA-256 checksum."
    }
    $expected_sha256 = $expected_sha256.ToLowerInvariant()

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

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($explicit_mirror) {
        $candidates.Add((Format-DownloadUrl -url $url -mirror_prefix $explicit_mirror))
    } else {
        foreach ($pu in $preferred_urls) {
            if ($pu) { $candidates.Add($pu) }
        }
        foreach ($m in (Get-CandidateMirrors -explicit_mirror "")) {
            $candidates.Add((Format-DownloadUrl -url $url -mirror_prefix $m))
        }
    }

    $downloaded = $false
    for ($i = 0; $i -lt $candidates.Count; $i++) {
        $finalUrl = $candidates[$i]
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
                throw "Internal error: expected SHA-256 missing during download verification."
            }
        }
        if ($i + 1 -lt $candidates.Count) {
            Write-Warn (T "try_mirror" @($candidates[$i + 1]))
        }
    }

    if (-not $downloaded) {
        throw "Failed to download $(Split-Path -Leaf $dest_path) from all sources."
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
    if (Test-Path -LiteralPath $modTarget) {
        Remove-Item -LiteralPath $modTarget -Recurse -Force
        Write-Ok "Removed mod directory: $modTarget"
    } else {
        Write-Warn "Mod directory not found (already removed): $modTarget"
    }

    $defaultDataDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "SpireAdvisor" } else { "" }
    $defaultModelsDir = if ($defaultDataDir) { Join-Path $defaultDataDir "models" } else { "" }

    if ($purge) {
        if ($defaultDataDir -and (Test-Path -LiteralPath $defaultDataDir)) {
            if ((Split-Path -Leaf $defaultDataDir) -ieq "SpireAdvisor") {
                Remove-Item -LiteralPath $defaultDataDir -Recurse -Force
                Write-Ok "Purged default data directory: $defaultDataDir"
            }
        }

        if ($target_models_dir -and (Test-Path -LiteralPath $target_models_dir)) {
            $normTarget = $target_models_dir.TrimEnd('\', '/')
            $normDefaultModels = if ($defaultModelsDir) { $defaultModelsDir.TrimEnd('\', '/') } else { "" }
            if ($normTarget -ine $normDefaultModels) {
                $removedCount = 0
                foreach ($pt in @(Get-ChildItem -LiteralPath $target_models_dir -Filter "*.pt" -File -ErrorAction SilentlyContinue)) {
                    Remove-Item -LiteralPath $pt.FullName -Force
                    $removedCount++
                }
                $cfgFile = Join-Path $target_models_dir "SpireAdvisor.config.json"
                if (Test-Path -LiteralPath $cfgFile) {
                    Remove-Item -LiteralPath $cfgFile -Force
                    $removedCount++
                }
                $remaining = @(Get-ChildItem -LiteralPath $target_models_dir -Force -ErrorAction SilentlyContinue)
                if ($remaining.Count -eq 0) {
                    Remove-Item -LiteralPath $target_models_dir -Force -ErrorAction SilentlyContinue
                    $parentDir = Split-Path -Parent $target_models_dir
                    if ($parentDir -and ((Split-Path -Leaf $parentDir) -ieq "SpireAdvisor") -and (Test-Path -LiteralPath $parentDir)) {
                        $parentRemaining = @(Get-ChildItem -LiteralPath $parentDir -Force -ErrorAction SilentlyContinue)
                        if ($parentRemaining.Count -eq 0) {
                            Remove-Item -LiteralPath $parentDir -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
                Write-Ok "Purged $removedCount SpireAdvisor file(s) in custom directory: $target_models_dir"
            }
        }
    } else {
        $keptPath = if ($defaultDataDir -and $target_models_dir -and ($target_models_dir.TrimEnd('\', '/') -ieq $defaultModelsDir.TrimEnd('\', '/'))) { $defaultDataDir } else { $target_models_dir }
        Write-Host "    Kept models & config in $keptPath (pass -purgedata to remove)."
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

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Format-Win32Arg {
    param([string]$Value)
    if ([string]::IsNullOrEmpty($Value)) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }
    $escaped = ($Value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Invoke-ElevatedRelaunch {
    param(
        [string]$resolved_game_dir,
        [string]$resolved_models_dir
    )
    $tempScript = $null
    $scriptFile = $SCRIPT_SELF_PATH
    $isTempScript = $false
    if (-not $scriptFile -or (-not (Test-Path -LiteralPath $scriptFile))) {
        if (-not $SCRIPT_SELF_TEXT) { return $false }
        $tempScript = Join-Path $env:TEMP ("SpireAdvisorInstaller_elevated_" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".ps1")
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $scriptBytes = $utf8NoBom.GetBytes($SCRIPT_SELF_TEXT)
        [System.IO.File]::WriteAllBytes($tempScript, $scriptBytes)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        try {
            $expectedHash = ([System.BitConverter]::ToString($sha.ComputeHash($scriptBytes)) -replace '-', '').ToLowerInvariant()
        } finally {
            $sha.Dispose()
        }
        $scriptFile = $tempScript
        $isTempScript = $true
    }

    $argList = New-Object System.Collections.Generic.List[string]
    $argList.Add("-NoExit")
    $argList.Add("-ExecutionPolicy")
    $argList.Add("Bypass")

    if ($isTempScript) {
        $fwdParams = @{}
        if ($resolved_game_dir) { $fwdParams["gamedir"] = $resolved_game_dir }
        if ($resolved_models_dir) { $fwdParams["modelsdir"] = $resolved_models_dir }
        if ($roles -and $roles.Count -gt 0) { $fwdParams["roles"] = @($roles) }
        if ($advisortag -and $advisortag -ne "latest") { $fwdParams["advisortag"] = $advisortag }
        if ($weightstag -and $weightstag -ne "latest") { $fwdParams["weightstag"] = $weightstag }
        if ($mirror) { $fwdParams["mirror"] = $mirror }
        if ($localadvisorzip) { $fwdParams["localadvisorzip"] = $localadvisorzip }
        if ($localweightspath) { $fwdParams["localweightspath"] = $localweightspath }
        if ($lang) { $fwdParams["lang"] = $lang }
        if ($force) { $fwdParams["force"] = $true }
        if ($skipversioncheck) { $fwdParams["skipversioncheck"] = $true }
        if ($uninstall) { $fwdParams["uninstall"] = $true }
        if ($purgedata) { $fwdParams["purgedata"] = $true }
        if ($yes) { $fwdParams["yes"] = $true }

        $paramsJsonB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes(($fwdParams | ConvertTo-Json -Compress)))
        $pathB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($tempScript))
        $bootstrap = @"
`$ErrorActionPreference = 'Stop'
`$p = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$pathB64'))
`$j = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$paramsJsonB64'))
`$b = [System.IO.File]::ReadAllBytes(`$p)
`$s = [System.Security.Cryptography.SHA256]::Create()
try { `$h = ([BitConverter]::ToString(`$s.ComputeHash(`$b)) -replace '-', '').ToLowerInvariant() } finally { `$s.Dispose() }
if (`$h -ne '$expectedHash') { throw 'SECURITY ERROR: Elevated script integrity check failed (possible TOCTOU tampering).' }
`$raw = ConvertFrom-Json `$j
`$splat = @{}
foreach (`$prop in `$raw.PSObject.Properties) {
    if (`$prop.Value -is [System.Array]) { `$splat[`$prop.Name] = @(`$prop.Value) }
    else { `$splat[`$prop.Name] = `$prop.Value }
}
`$sb = [scriptblock]::Create([System.Text.Encoding]::UTF8.GetString(`$b))
& `$sb @splat
"@
        $encodedCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($bootstrap))
        $argList.Add("-EncodedCommand")
        $argList.Add($encodedCmd)
    } else {
        $argList.Add("-File")
        $argList.Add((Format-Win32Arg $scriptFile))
        if ($resolved_game_dir) { $argList.Add("-gamedir"); $argList.Add((Format-Win32Arg $resolved_game_dir)) }
        if ($resolved_models_dir) { $argList.Add("-modelsdir"); $argList.Add((Format-Win32Arg $resolved_models_dir)) }
        if ($roles -and $roles.Count -gt 0) { $argList.Add("-roles"); $argList.Add((Format-Win32Arg ($roles -join ","))) }
        if ($advisortag -and $advisortag -ne "latest") { $argList.Add("-advisortag"); $argList.Add((Format-Win32Arg $advisortag)) }
        if ($weightstag -and $weightstag -ne "latest") { $argList.Add("-weightstag"); $argList.Add((Format-Win32Arg $weightstag)) }
        if ($mirror) { $argList.Add("-mirror"); $argList.Add((Format-Win32Arg $mirror)) }
        if ($localadvisorzip) { $argList.Add("-localadvisorzip"); $argList.Add((Format-Win32Arg $localadvisorzip)) }
        if ($localweightspath) { $argList.Add("-localweightspath"); $argList.Add((Format-Win32Arg $localweightspath)) }
        if ($lang) { $argList.Add("-lang"); $argList.Add((Format-Win32Arg $lang)) }
        if ($force) { $argList.Add("-force") }
        if ($skipversioncheck) { $argList.Add("-skipversioncheck") }
        if ($uninstall) { $argList.Add("-uninstall") }
        if ($purgedata) { $argList.Add("-purgedata") }
        if ($yes) { $argList.Add("-yes") }
    }

    Write-Step (T "elevate_running")
    try {
        Start-Process -FilePath "powershell.exe" -Verb RunAs -Wait -ArgumentList ($argList -join " ")
        Write-Ok (T "elevate_done")
        return $true
    } catch {
        Write-Warn (T "elevate_cancel")
        return $false
    } finally {
        if ($tempScript -and (Test-Path -LiteralPath $tempScript)) {
            Remove-Item -Force -ErrorAction SilentlyContinue $tempScript
        }
    }
}

function Assert-DirectoryWritable {
    param([string]$target_path, [string]$hint)
    $probeDir = $target_path
    while ($probeDir -and (-not (Test-Path $probeDir))) {
        $parent = Split-Path -Parent $probeDir
        if ($parent -eq $probeDir) { break }
        $probeDir = $parent
    }
    $errMsg = $null
    if (-not $probeDir -or (-not (Test-Path $probeDir))) {
        $errMsg = (T "no_write_perm" @($target_path)) + "`n" + $hint
    } else {
        $probeFile = Join-Path $probeDir (".sa_write_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        try {
            [System.IO.File]::WriteAllText($probeFile, "")
            Remove-Item -Force -ErrorAction SilentlyContinue $probeFile
            return
        } catch {
            $errMsg = (T "no_write_perm" @($target_path)) + " ($($_.Exception.Message))`n" + $hint
        }
    }
    if ((-not $yes) -and (-not (Test-IsAdministrator))) {
        Write-Warn (T "no_write_perm" @($target_path))
        $ans = (Read-Host (T "ask_elevate")).Trim().ToLowerInvariant()
        if (-not $ans -or $ans -eq "y" -or $ans -eq "yes") {
            if (Invoke-ElevatedRelaunch -resolved_game_dir $resolvedGameDir -resolved_models_dir $resolvedModelsDir) {
                throw "__ELEVATED_DONE__"
            }
        }
    }
    throw $errMsg
}

function Resolve-ModelsDirInteractive {
    param(
        [string]$default_models_dir,
        [string]$game_root,
        [string]$title_key = "models_dir_title"
    )
    $modLocalModelsDir = [System.IO.Path]::Combine($game_root, "mods\SpireAdvisor\models")
    Write-Host ""
    Write-Host (T $title_key) -ForegroundColor Cyan
    Write-Host (T "models_dir_1" @($default_models_dir))
    Write-Host (T "models_dir_2" @($modLocalModelsDir))
    Write-Host (T "models_dir_3")
    $choice = (Read-Host (T "models_dir_prompt")).Trim()
    if (-not $choice -or $choice -eq "1") {
        return $default_models_dir
    }
    if ($choice -eq "2") {
        return $modLocalModelsDir
    }
    if ($choice -eq "3") {
        $custom = (Read-Host (T "models_dir_input")).Trim().Trim('"').TrimEnd('\', '/')
        if (-not $custom) {
            throw (T "models_dir_empty")
        }
        return $custom
    }
    $directPath = $choice.Trim('"').TrimEnd('\', '/')
    if ($directPath -match '^[A-Za-z]:\\' -or $directPath -match '^\\\\') {
        return $directPath
    }
    throw (T "models_dir_invalid" @($choice))
}

function Move-ModelsDirectory {
    param(
        [string]$source_dir,
        [string]$target_dir
    )
    $srcNorm = $source_dir.TrimEnd('\', '/')
    $dstNorm = $target_dir.TrimEnd('\', '/')
    if ($srcNorm -ieq $dstNorm) {
        Write-Warn (T "move_same_dir")
        return
    }
    if (-not (Test-Path -LiteralPath $srcNorm)) {
        Write-Warn (T "move_no_models" @($srcNorm))
        return
    }
    $ptFiles = @(Get-ChildItem -LiteralPath $srcNorm -Filter "*.pt" -File -ErrorAction SilentlyContinue)
    if ($ptFiles.Count -eq 0) {
        Write-Warn (T "move_no_models" @($srcNorm))
        return
    }
    Assert-DirectoryWritable -target_path $dstNorm -hint (T "hint_modelsdir_perm")
    if (-not (Test-Path -LiteralPath $dstNorm)) {
        New-Item -ItemType Directory -Force -Path $dstNorm | Out-Null
    }
    $movedCount = 0
    foreach ($f in $ptFiles) {
        $destFile = [System.IO.Path]::Combine($dstNorm, $f.Name)
        Copy-Item -LiteralPath $f.FullName -Destination $destFile -Force
        if (-not (Test-Path -LiteralPath $destFile)) {
            throw "Failed to copy $($f.Name) to $dstNorm"
        }
        $destInfo = Get-Item -LiteralPath $destFile
        if ($destInfo.Length -ne $f.Length) {
            throw "Size mismatch after copying $($f.Name) to $dstNorm"
        }
        Remove-Item -LiteralPath $f.FullName -Force
        $movedCount++
    }
    $remaining = @(Get-ChildItem -LiteralPath $srcNorm -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        Remove-Item -LiteralPath $srcNorm -Force -ErrorAction SilentlyContinue
    }
    Write-Ok (T "move_done" @($movedCount, $srcNorm, $dstNorm))
}

function Invoke-UninstallModelsOnly {
    param([string]$target_models_dir)
    if (-not (Test-Path -LiteralPath $target_models_dir)) {
        Write-Warn (T "models_not_found" @($target_models_dir))
        return
    }
    $ptFiles = @(Get-ChildItem -LiteralPath $target_models_dir -Filter "*.pt" -File -ErrorAction SilentlyContinue)
    if ($ptFiles.Count -eq 0) {
        Write-Warn (T "models_not_found" @($target_models_dir))
        return
    }
    foreach ($f in $ptFiles) {
        Remove-Item -LiteralPath $f.FullName -Force
    }
    $remaining = @(Get-ChildItem -LiteralPath $target_models_dir -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        Remove-Item -LiteralPath $target_models_dir -Force -ErrorAction SilentlyContinue
    }
    Write-Ok (T "uninstall_models_done" @($ptFiles.Count, $target_models_dir))
}

# ==================== Main ====================
$defaultModelsDir = Join-Path $env:LOCALAPPDATA "SpireAdvisor\models"
$resolvedModelsDir = if ($modelsdir) { $modelsdir } else { $defaultModelsDir }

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
$checksumManifest = $null

if ((-not $localadvisorzip) -or ((-not ($normalizedRoles -contains "none")) -and (-not $localweightspath))) {
    $checksumManifest = Get-VerifiedChecksumsManifest -explicit_mirror $mirror
}

if (-not $localadvisorzip) {
    Write-Step (T "checking_release")
    $advRelease = Get-GitHubRelease -repo "YuuLuo/spire-advisor" -tag $advisortag -manifest $checksumManifest
    $advAsset = $advRelease.assets | Where-Object { $_.name -match '^SpireAdvisor-v.*-STS2-.*\.zip$' } | Select-Object -First 1
    if (-not $advAsset) {
        throw "Could not find SpireAdvisor release zip asset in $($advRelease.tag_name)."
    }
    [void](Assert-SafeAssetName -name $advAsset.name)
    [void](Assert-TrustedDownloadUrl -url $advAsset.browser_download_url)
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

if ((-not $modelsdir) -and (-not $yes) -and (-not ($normalizedRoles -contains "none"))) {
    $resolvedModelsDir = Resolve-ModelsDirInteractive -default_models_dir $resolvedModelsDir -game_root $resolvedGameDir
    $destHasPts = (Test-Path -LiteralPath $resolvedModelsDir) -and (@(Get-ChildItem -LiteralPath $resolvedModelsDir -Filter "*.pt" -File -ErrorAction SilentlyContinue).Count -gt 0)
    if (-not $destHasPts) {
        $knownDirs = @($defaultModelsDir, [System.IO.Path]::Combine($resolvedGameDir, "mods\SpireAdvisor\models"))
        foreach ($kd in $knownDirs) {
            if ($kd.TrimEnd('\', '/') -ine $resolvedModelsDir.TrimEnd('\', '/') -and (Test-Path -LiteralPath $kd)) {
                $existingPts = @(Get-ChildItem -LiteralPath $kd -Filter "*.pt" -File -ErrorAction SilentlyContinue)
                if ($existingPts.Count -gt 0) {
                    $ans = (Read-Host (T "found_existing_models" @($kd, $existingPts.Count, $resolvedModelsDir))).Trim().ToLowerInvariant()
                    if (-not $ans -or $ans -eq "y" -or $ans -eq "yes") {
                        Move-ModelsDirectory -source_dir $kd -target_dir $resolvedModelsDir
                    }
                    break
                }
            }
        }
    }
}

$netRelease = $null
if ((-not ($normalizedRoles -contains "none")) -and (-not $localweightspath)) {
    $netRelease = Get-GitHubRelease -repo "YuuLuo/spirenet" -tag $weightstag -manifest $checksumManifest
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
    Write-Host (T "menu_4")
    Write-Host (T "menu_5")
    $choice = (Read-Host (T "menu_prompt")).Trim()
    if (-not $choice) { $choice = "1" }
    switch ($choice) {
        "1" { Write-Ok (T "menu_keep"); return }
        "2" { $force = $true }
        "3" {
            $moveTarget = Resolve-ModelsDirInteractive -default_models_dir $defaultModelsDir -game_root $resolvedGameDir -title_key "move_target_title"
            Move-ModelsDirectory -source_dir $resolvedModelsDir -target_dir $moveTarget
            return
        }
        "4" { Invoke-UninstallModelsOnly -target_models_dir $resolvedModelsDir; return }
        "5" { Invoke-Uninstall -game_root $resolvedGameDir -target_models_dir $resolvedModelsDir -purge:$purgedata; return }
        default { Write-Warn (T "menu_invalid"); return }
    }
}

try {
if ($force -or (-not $modOk)) {
    $modDirCheck = Join-Path $resolvedGameDir "mods\SpireAdvisor"
    $checkTarget = if (Test-Path $modDirCheck) { $modDirCheck } else { Join-Path $resolvedGameDir "mods" }
    Assert-DirectoryWritable -target_path $checkTarget -hint (T "hint_gamedir_perm")
}
if ((-not ($normalizedRoles -contains "none")) -and ($force -or (-not $weightsOk))) {
    Assert-DirectoryWritable -target_path $resolvedModelsDir -hint (T "hint_modelsdir_perm")
}
} catch {
    if ($_.Exception.Message -eq "__ELEVATED_DONE__") { return }
    throw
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
            $safeAdvName = Assert-SafeAssetName -name $advAsset.name
            $advSha = if ($advAsset.sha256) { [string]$advAsset.sha256 } else { Find-Sha256InReleaseBody -body $advRelease.body -filename $safeAdvName }
            $advisorZipPath = Join-Path $cacheDir $safeAdvName
            Write-Step "Downloading $safeAdvName ($($advRelease.tag_name))..."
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
            $hasPtAssets = ($netRelease.assets | Where-Object { $_.name -match '\.pt$' } | Select-Object -First 1) -ne $null
            $packAsset = $netRelease.assets | Where-Object { $_.name -match '^STS2-.*\.zip$' } | Select-Object -First 1
            if ($packAsset -and ($mirror -or (-not $hasPtAssets))) {
                $safePackName = Assert-SafeAssetName -name $packAsset.name
                [void](Assert-TrustedDownloadUrl -url $packAsset.browser_download_url)
                $packSha = if ($packAsset.sha256) { [string]$packAsset.sha256 } else { Find-Sha256InReleaseBody -body $netRelease.body -filename $safePackName }
                $packZipPath = Join-Path $cacheDir $safePackName
                Write-Step "Downloading all-role weights pack $safePackName ($($netRelease.tag_name))..."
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
                $safeRoleName = Assert-SafeAssetName -name $roleAsset.name
                [void](Assert-TrustedDownloadUrl -url $roleAsset.browser_download_url)
                $roleSha = if ($roleAsset.sha256) { [string]$roleAsset.sha256 } else { Find-Sha256InReleaseBody -body $netRelease.body -filename $safeRoleName }
                $destPt = Join-Path $resolvedModelsDir $safeRoleName
                $hfUrls = @($HF_WEIGHTS_MIRRORS | ForEach-Object { "$_/${safeRoleName}?download=true" })
                Write-Step "Downloading $role weights ($safeRoleName)..."
                Invoke-DownloadWithVerify -url $roleAsset.browser_download_url -dest_path $destPt -expected_sha256 $roleSha -explicit_mirror $mirror -preferred_urls $hfUrls -force_download:$force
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
