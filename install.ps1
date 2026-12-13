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
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$BUILTIN_MIRRORS = @(
    "https://gh-proxy.com/",
    "https://v4.gh-proxy.org/",
    "https://ghfast.top/",
    "https://ghproxy.net/"
)

function Test-IsMainlandChinaUser {
    try {
        if ((Get-Culture).Name -ieq "zh-CN") { return $true }
    } catch {}
    try {
        if ([System.Globalization.CultureInfo]::InstalledUICulture.Name -ieq "zh-CN") { return $true }
    } catch {}
    try {
        if ([System.Globalization.RegionInfo]::CurrentRegion.TwoLetterISORegionName -ieq "CN") { return $true }
    } catch {}
    return $false
}

$HF_WEIGHTS_MIRRORS = if (Test-IsMainlandChinaUser) {
    @(
        "https://hf-mirror.com/Losmus/spirenet-sts2/resolve/main",
        "https://huggingface.co/Losmus/spirenet-sts2/resolve/main"
    )
} else {
    @(
        "https://huggingface.co/Losmus/spirenet-sts2/resolve/main",
        "https://hf-mirror.com/Losmus/spirenet-sts2/resolve/main"
    )
}

$CHECKSUMS_RAW_URL = "https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/checksums.json"
$CHECKSUMS_SIG_RAW_URL = "https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/checksums.json.sig"
# Set to RSAKeyValue XML from `.github/scripts/keygen.py` once CHECKSUMS_SIGNING_KEY is configured.
$CHECKSUMS_PUBLIC_KEY_XML = "<RSAKeyValue><Modulus>4mRydknI8rZo2p8KcRqbqtsINcBmwQn5NkgrBIzsAV5UbaSX0O8KWRDJch/EUoOsiJxqPLeOmGxqu0Q+7nrDchXxKZEl28FFyJsrc11dEMJUAD76v4kWfalL3yXWtdjPHOusY2LsIfTShCLSrDpdZbOqyFAusEpFncfhBpuGPdun/+fCESX3w6Xw2lzFMWeMjmsfVJN4dtbeLgdeFa5XxBQ4C3eqdPiyYltHdgvQjHccLckCcTSiK1LbF8BXJXgV5aRWYD9P+70kgOKJCfrTXCHJd7K1t6pa/VZeG7amlrI6JIOaNhcJ42YDl4HZgMaDf3dL5tHPATEZrvwhwibKHQ==</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"
$ALLOWED_ASSET_NAME_REGEX = '^[A-Za-z0-9._][A-Za-z0-9._-]*$'
$ALLOWED_DOWNLOAD_URL_REGEX = '^https://github\.com/(YuuLuo|Losmus)/'
$MIN_MANIFEST_GENERATED_AT = "2026-12-09T00:00:00Z"

function Resolve-UiLang {
    param([string]$explicit_lang)
    if ($explicit_lang -eq "zh" -or $explicit_lang -eq "en") { return $explicit_lang }
    try {
        if ((Get-Culture).TwoLetterISOLanguageName -eq "zh") { return "zh" }
    } catch {}
    try {
        if ([System.Globalization.CultureInfo]::InstalledUICulture.TwoLetterISOLanguageName -eq "zh") { return "zh" }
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
        offline_advisor_warn  = "\u4f7f\u7528\u672c\u5730\u79bb\u7ebf Mod \u538b\u7f29\u5305\uff08\u5df2\u8df3\u8fc7\u4e91\u7aef\u7b7e\u540d\u4e0e SHA-256 \u6821\u9a8c\uff09\uff0c\u8bf7\u786e\u4fdd\u6587\u4ef6\u6765\u81ea\u5b98\u65b9\u53ef\u4fe1\u6e20\u9053: {0}"
        offline_weights_warn   = "\u4f7f\u7528\u672c\u5730\u79bb\u7ebf\u6743\u91cd\u8def\u5f84\uff08\u5df2\u8df3\u8fc7\u4e91\u7aef\u7b7e\u540d\u4e0e SHA-256 \u6821\u9a8c\uff09\uff0c\u8bf7\u786e\u4fdd\u6587\u4ef6\u6765\u81ea\u5b98\u65b9\u53ef\u4fe1\u6e20\u9053: {0}"
        uninstall_failed_hint  = "\u5220\u9664\u5931\u8d25: {0}\u3002\u8bf7\u5148\u5b8c\u5168\u9000\u51fa\u300a\u6740\u622e\u5c16\u58542\u300b\u53ca\u540e\u53f0 Python \u8fdb\u7a0b\uff0c\u5e76\u4ee5\u7ba1\u7406\u5458\u8eab\u4efd\u91cd\u8bd5\u3002"
        uninstall_purge_prompt = "\u662f\u5426\u540c\u65f6\u5220\u9664\u6a21\u578b\u6743\u91cd\u4e0e\u914d\u7f6e\uff1f[y/N]"
        partial_detected       = "\u68c0\u6d4b\u5230\u672c\u5730\u5df2\u5b58\u5728 SpireAdvisor\uff08\u6587\u4ef6\u4e0d\u5b8c\u6574\u3001\u6743\u91cd\u7f3a\u5931\u6216\u6709\u65b0\u7248\u672c\uff09\uff1a"
        partial_menu_1         = "  [1] \u4fee\u590d / \u66f4\u65b0\u5230\u6700\u65b0\u7248\u672c\uff08\u63a8\u8350\uff0c\u76f4\u63a5\u6309\u56de\u8f66\uff09"
        partial_menu_2         = "  [2] \u5378\u8f7d SpireAdvisor"
        partial_menu_3         = "  [3] \u53d6\u6d88\u5e76\u9000\u51fa"
        partial_menu_prompt             = "\u8bf7\u8f93\u5165\u9009\u9879 [1-3\uff0c\u9ed8\u8ba4 1]"
        version_unknown_skip            = "\u65e0\u6cd5\u4ece Mod \u5305\u540d\u8bc6\u522b\u76ee\u6807\u6e38\u620f\u7248\u672c\uff0c\u5df2\u8df3\u8fc7\u81ea\u52a8\u7248\u672c\u6821\u9a8c\u3002"
        version_mismatch_title          = "\u6e38\u620f\u7248\u672c\u4e0e\u5f53\u524d Mod \u4e0d\u4e00\u81f4\uff08\u5f53\u524d\u6e38\u620f: {0}\uff0cMod \u9002\u914d: {1}\uff09\u3002\u8bf7\u5173\u6ce8\u539f\u4f5c\u8005\u66f4\u65b0\u516c\u544a\u3002"
        version_mismatch_opt_cancel     = "  [1] \u53d6\u6d88\u5b89\u88c5\uff08\u63a8\u8350\uff0c\u76f4\u63a5\u6309\u56de\u8f66\uff09"
        version_mismatch_opt_anyway     = "  [2] \u4ecd\u8981\u5b89\u88c5\u65e7\u7248\u672c\uff08\u4e0d\u63a8\u8350\uff09"
        version_mismatch_prompt         = "\u8bf7\u8f93\u5165\u9009\u9879 [1-2\uff0c\u9ed8\u8ba4 1]"
        version_mismatch_risk           = "\u98ce\u9669\u63d0\u793a\uff1a\u5728\u6e38\u620f\u7248\u672c {0} \u4e0a\u5f3a\u884c\u5b89\u88c5\u9002\u914d {1} \u7684\u65e7\u7248\u672c Mod\uff0c\u53ef\u80fd\u5bfc\u81f4 Mod \u65e0\u6cd5\u52a0\u8f7d\u3001\u6e38\u620f\u62a5\u9519\u3001\u95ea\u9000\u3001\u5b58\u6863\u5f02\u5e38\u6216\u5efa\u8bae\u5931\u51c6\u7b49\u98ce\u9669\u3002"
        version_mismatch_opt_confirm    = "  [2] \u786e\u5b9a\u5b89\u88c5"
        version_mismatch_confirm_prompt = "\u8bf7\u518d\u6b21\u786e\u8ba4 [1-2\uff0c\u9ed8\u8ba4 1]"
        version_mismatch_cancelled      = "\u5df2\u53d6\u6d88\u5b89\u88c5\uff0c\u672a\u505a\u4efb\u4f55\u6539\u52a8\u3002\u8bf7\u5173\u6ce8\u539f\u4f5c\u8005\u66f4\u65b0\u516c\u544a\u3002"
        version_mismatch_confirmed      = "\u7528\u6237\u5df2\u4e8c\u6b21\u786e\u8ba4\u5f3a\u884c\u5b89\u88c5\u65e7\u7248\u672c Mod\uff08\u6e38\u620f: {0}\uff0cMod \u9002\u914d: {1}\uff09\u3002"
        local_found_title               = "\u68c0\u6d4b\u5230\u811a\u672c\u540c\u76ee\u5f55 ({0}) \u5b58\u5728\u672c\u5730\u6587\u4ef6\uff1a"
        local_found_warn                = "\u63d0\u793a\uff1a\u4f7f\u7528\u672c\u5730\u6587\u4ef6\u5c06\u8df3\u8fc7\u4e91\u7aef\u7b7e\u540d\u4e0e SHA-256 \u6821\u9a8c\uff0c\u8bf7\u786e\u4fdd\u6587\u4ef6\u6765\u81ea\u5b98\u65b9\u53ef\u4fe1\u6e20\u9053\u3002"
        local_found_opt_use             = "  [1] \u4f7f\u7528\u4e0a\u8ff0\u672c\u5730\u6587\u4ef6\u5b89\u88c5\uff08\u8df3\u8fc7\u4e0b\u8f7d\uff0c\u63a8\u8350\uff0c\u76f4\u63a5\u6309\u56de\u8f66\uff09"
        local_found_opt_remote          = "  [2] \u4ecd\u4ece\u8fdc\u7a0b\u4e0b\u8f7d\u6700\u65b0\u5b98\u65b9\u7248\u672c"
        local_found_prompt              = "\u8bf7\u8f93\u5165\u9009\u9879 [1-2\uff0c\u9ed8\u8ba4 1]"
        local_found_using               = "\u5df2\u9009\u62e9\u4f7f\u7528\u672c\u5730\u6587\u4ef6\u8fdb\u884c\u5b89\u88c5\u3002"
        local_found_remote              = "\u5df2\u9009\u62e9\u4ece\u8fdc\u7a0b\u4e0b\u8f7d\u3002"
        local_found_pt_label            = "{0} \u4e2a .pt \u6587\u4ef6 ({1})"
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
        offline_advisor_warn  = "Using local offline mod archive (cloud signature & SHA-256 verification skipped); ensure it comes from a trusted source: {0}"
        offline_weights_warn   = "Using local offline weights path (cloud signature & SHA-256 verification skipped); ensure it comes from a trusted source: {0}"
        uninstall_failed_hint  = "Failed to remove: {0}. Please close Slay the Spire 2 and any background Python process, then retry as Administrator."
        uninstall_purge_prompt = "Also delete model weights and config? [y/N]"
        partial_detected       = "Detected an existing SpireAdvisor install (incomplete files, missing weights, or update available):"
        partial_menu_1         = "  [1] Repair / upgrade to latest version (recommended, press Enter)"
        partial_menu_2         = "  [2] Uninstall SpireAdvisor"
        partial_menu_3         = "  [3] Cancel and exit"
        partial_menu_prompt             = "Choose an option [1-3, default 1]"
        version_unknown_skip            = "Could not determine target game version from Mod archive name; skipping automatic version check."
        version_mismatch_title          = "Game version mismatch (Game: {0}, Mod expects: {1}). Please check the original author's update announcements."
        version_mismatch_opt_cancel     = "  [1] Cancel installation (recommended, press Enter)"
        version_mismatch_opt_anyway     = "  [2] Install older version anyway (not recommended)"
        version_mismatch_prompt         = "Choose an option [1-2, default 1]"
        version_mismatch_risk           = "Risk warning: Installing an older Mod built for {1} on game version {0} may cause the Mod to fail to load, errors, crashes, save issues, or inaccurate advice."
        version_mismatch_opt_confirm    = "  [2] Confirm install"
        version_mismatch_confirm_prompt = "Confirm again [1-2, default 1]"
        version_mismatch_cancelled      = "Installation cancelled without changes. Please check the original author's update announcements."
        version_mismatch_confirmed      = "User confirmed installing older Mod version despite mismatch (Game: {0}, Mod expects: {1})."
        local_found_title               = "Detected local file(s) next to the script ({0}):"
        local_found_warn                = "Note: Using local files skips cloud signature and SHA-256 verification. Ensure they come from a trusted official source."
        local_found_opt_use             = "  [1] Use these local file(s) to install (skip download, recommended, press Enter)"
        local_found_opt_remote          = "  [2] Still download the latest official release remotely"
        local_found_prompt              = "Choose an option [1-2, default 1]"
        local_found_using               = "Using local file(s) for installation."
        local_found_remote              = "Downloading remotely instead."
        local_found_pt_label            = "{0} .pt file(s) ({1})"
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
            if ($val -and (Test-Path -LiteralPath $val)) {
                $norm = $val.Replace('/', '\').TrimEnd('\')
                if (-not $steamPaths.Contains($norm)) { $steamPaths.Add($norm) }
            }
        }
    }

    $libs = New-Object System.Collections.Generic.List[string]
    foreach ($sp in $steamPaths) {
        if (-not $libs.Contains($sp)) { $libs.Add($sp) }
        $vdf = Join-Path $sp "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) {
            $content = Get-Content -LiteralPath $vdf -Raw -Encoding UTF8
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
    if (-not $inputDir -or -not (Test-Path -LiteralPath $inputDir)) {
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

function Assert-ValidMirror {
    param([string]$mirror_url)
    if ([string]::IsNullOrEmpty($mirror_url)) { return "" }
    if ($mirror_url -notmatch '^https://[^\s]+$') {
        throw "Invalid -mirror URL (must start with https:// and contain no whitespace): '$mirror_url'"
    }
    return $mirror_url
}

function Assert-ValidTag {
    param([string]$tag_val, [string]$param_name)
    if ([string]::IsNullOrWhiteSpace($tag_val) -or $tag_val -eq "." -or $tag_val -eq ".." -or ($tag_val -notmatch '^[A-Za-z0-9._][A-Za-z0-9._-]*$')) {
        throw "Invalid $param_name value rejected: '$tag_val'"
    }
    return $tag_val
}

function Assert-ValidRoleName {
    param([string]$role_val)
    if ([string]::IsNullOrWhiteSpace($role_val) -or ($role_val -notmatch '^[a-z0-9_-]+$')) {
        throw "Invalid role name rejected: '$role_val'"
    }
    return $role_val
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
    param([string]$url, [string]$dest_path, [int]$timeout_sec = 8, [long]$max_bytes = 1048576)
    $prevProgress = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        Invoke-WebRequest -Uri $url -OutFile $dest_path -TimeoutSec $timeout_sec -UseBasicParsing -ErrorAction Stop | Out-Null
        if (-not (Test-Path -LiteralPath $dest_path)) { return $false }
        $len = (Get-Item -LiteralPath $dest_path).Length
        if ($len -le 0 -or $len -gt $max_bytes) {
            Remove-Item -LiteralPath $dest_path -Force -ErrorAction SilentlyContinue
            return $false
        }
        return $true
    } catch {
        Remove-Item -LiteralPath $dest_path -Force -ErrorAction SilentlyContinue
        return $false
    } finally {
        $ProgressPreference = $prevProgress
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
        if ($explicit_mirror -and -not ($mirrors -contains "")) {
            $mirrors = @($mirrors) + @("")
        }
        $anyJsonFetched = $false
        foreach ($m in $mirrors) {
            $jUrl = Format-DownloadUrl -url $CHECKSUMS_RAW_URL -mirror_prefix $m
            $sUrl = Format-DownloadUrl -url $CHECKSUMS_SIG_RAW_URL -mirror_prefix $m
            try { if ([System.IO.File]::Exists($jsonPath)) { [System.IO.File]::Delete($jsonPath) } } catch {}
            try { if ([System.IO.File]::Exists($sigPath)) { [System.IO.File]::Delete($sigPath) } } catch {}
            if (Invoke-RawFetchBytes -url $jUrl -dest_path $jsonPath -timeout_sec 8 -max_bytes 1048576) {
                $anyJsonFetched = $true
                if (Invoke-RawFetchBytes -url $sUrl -dest_path $sigPath -timeout_sec 8 -max_bytes 4096) {
                    if (Test-ChecksumsSignature -json_path $jsonPath -sig_path $sigPath -pub_key_xml $CHECKSUMS_PUBLIC_KEY_XML) {
                        $rawJson = Get-Content -LiteralPath $jsonPath -Raw -Encoding UTF8
                        $parsed = ($rawJson | ConvertFrom-Json)
                        if ($parsed.generated_at -and ([string]$parsed.generated_at -lt $MIN_MANIFEST_GENERATED_AT)) {
                            Write-Warn "Stale checksums manifest (generated_at=$($parsed.generated_at) < $MIN_MANIFEST_GENERATED_AT) from $jUrl; trying next source."
                            continue
                        }
                        return $parsed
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
        try {
            if ([System.IO.Directory]::Exists($tmpDir)) {
                [System.IO.Directory]::Delete($tmpDir, $true)
            }
        } catch {}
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
    Write-Warn "Signed checksums manifest unavailable for $repo ($tag); falling back to direct api.github.com."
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
    $namePattern = "(?:^|[\s``|\*])$escaped(?:$|[\s``|])"
    foreach ($line in ($body -split "`r?`n")) {
        if ($line -match $namePattern) {
            if ($line -match '\b([0-9a-fA-F]{64})\b') {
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
    if ($final_url -notmatch '^https://[^\s]+$') {
        Write-Warn "Refusing non-HTTPS download URL: $final_url"
        return $false
    }
    $curl = Get-Command "curl.exe" -ErrorAction SilentlyContinue
    if ($curl) {
        Write-Host "    Downloading: $final_url"
        & $curl.Source -L -C - --proto '=https' --connect-timeout 15 --retry 2 --retry-delay 2 --fail --progress-bar -o $dest_path -- $final_url
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        Remove-Item -LiteralPath $dest_path -Force -ErrorAction SilentlyContinue
        & $curl.Source -L --proto '=https' --connect-timeout 15 --retry 2 --retry-delay 2 --fail --progress-bar -o $dest_path -- $final_url
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
        return $false
    } else {
        Write-Host "    Downloading (Invoke-WebRequest): $final_url"
        $prevProgress = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'
        try {
            Invoke-WebRequest -Uri $final_url -OutFile $dest_path -TimeoutSec 300 -UseBasicParsing
            return $true
        } catch {
            return $false
        } finally {
            $ProgressPreference = $prevProgress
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
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    if ((-not $force_download) -and (Test-Path -LiteralPath $dest_path) -and $expected_sha256) {
        $existingHash = (Get-FileHash -LiteralPath $dest_path -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($existingHash -eq $expected_sha256) {
            Write-Ok "Cached file verified (SHA-256 match): $(Split-Path -Leaf $dest_path)"
            return
        }
    }

    if ($force_download -and (Test-Path -LiteralPath $dest_path)) {
        Remove-Item -LiteralPath $dest_path -Force -ErrorAction SilentlyContinue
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
                $actual = (Get-FileHash -LiteralPath $dest_path -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($actual -eq $expected_sha256) {
                    Write-Ok "SHA-256 verified: $actual"
                    $downloaded = $true
                    break
                }
                Write-Warn "SHA-256 mismatch from $finalUrl (expected $expected_sha256, got $actual); discarding."
                Remove-Item -LiteralPath $dest_path -Force -ErrorAction SilentlyContinue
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
        return $true
    }
    if (-not $expected_version) {
        Write-Warn (T "version_unknown_skip")
        return $true
    }
    $releaseInfoPath = Join-Path $game_root "release_info.json"
    if (-not (Test-Path -LiteralPath $releaseInfoPath)) {
        throw "Missing release_info.json in $game_root. Cannot verify game version (use -skipversioncheck to bypass)."
    }
    $info = Get-Content -LiteralPath $releaseInfoPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($info.version -ne $expected_version) {
        if ($yes) {
            throw "Game version mismatch! Found '$($info.version)' in release_info.json, expected '$expected_version'. Please check the original author's update announcements (or use -skipversioncheck to force)."
        }
        Write-Host ""
        Write-Warn (T "version_mismatch_title" @($info.version, $expected_version))
        Write-Host (T "version_mismatch_opt_cancel")
        Write-Host (T "version_mismatch_opt_anyway")
        $firstChoice = (Read-Host (T "version_mismatch_prompt")).Trim()
        if ($firstChoice -ne "2") {
            Write-Ok (T "version_mismatch_cancelled")
            return $false
        }
        Write-Host ""
        Write-Warn (T "version_mismatch_risk" @($info.version, $expected_version))
        Write-Host (T "version_mismatch_opt_cancel")
        Write-Host (T "version_mismatch_opt_confirm")
        $secondChoice = (Read-Host (T "version_mismatch_confirm_prompt")).Trim()
        if ($secondChoice -ne "2") {
            Write-Ok (T "version_mismatch_cancelled")
            return $false
        }
        Write-Warn (T "version_mismatch_confirmed" @($info.version, $expected_version))
        return $true
    }
    Write-Ok "Game version verified: $($info.version) (commit $($info.commit))"
    return $true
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
        if (-not (Test-Path -LiteralPath (Join-Path $modDir $rel))) {
            return $false
        }
    }
    if (-not $expected_mod_version) { return $true }
    try {
        $manifest = Get-Content -LiteralPath (Join-Path $modDir "SpireAdvisor.json") -Raw -Encoding UTF8 | ConvertFrom-Json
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
    if (-not (Test-Path -LiteralPath $target_models_dir)) { return $false }

    $checksumMap = Get-PtChecksumsFromReleaseBody -body $net_release.body
    if ($checksumMap.Count -eq 0) {
        $hasPtAssets = ($net_release.assets | Where-Object { $_.name -match '\.pt$' } | Select-Object -First 1) -ne $null
        $hasPackAsset = ($net_release.assets | Where-Object { $_.name -match '^STS2-.*\.zip$' } | Select-Object -First 1) -ne $null
        if ((-not $hasPtAssets) -and $hasPackAsset) {
            $localPts = @(Get-ChildItem -LiteralPath $target_models_dir -Filter "*.pt" -File -ErrorAction SilentlyContinue)
            return ($localPts.Count -gt 0)
        }
        return $false
    }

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
        if (-not (Test-Path -LiteralPath $fpath)) { return $false }
        $actual = (Get-FileHash -LiteralPath $fpath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $checksumMap[$fname]) { return $false }
    }
    return $true
}

function Remove-ItemWithHint {
    param([string]$path, [switch]$recurse)
    try {
        if ($recurse) {
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
        } else {
            Remove-Item -LiteralPath $path -Force -ErrorAction Stop
        }
    } catch {
        throw "$(T 'uninstall_failed_hint' @($path)) ($($_.Exception.Message))"
    }
}

function Confirm-PurgeData {
    param([switch]$explicit_purge, [switch]$non_interactive)
    if ($explicit_purge) { return $true }
    if ($non_interactive) { return $false }
    $ans = (Read-Host (T "uninstall_purge_prompt")).Trim().ToLowerInvariant()
    return ($ans -eq "y" -or $ans -eq "yes")
}

function Assert-ModNotInUse {
    param([string]$mod_dir)
    try {
        $proc = Get-Process -Name "SlayTheSpire2" -ErrorAction SilentlyContinue
        if ($proc) {
            throw "Slay the Spire 2 is currently running (PID: $(($proc | ForEach-Object { $_.Id }) -join ', ')). Please close the game before modifying SpireAdvisor."
        }
    } catch [System.Management.Automation.RuntimeException] {
        throw
    } catch {}

    if ($mod_dir) {
        $dllPath = Join-Path $mod_dir "SpireAdvisor.dll"
        if (Test-Path -LiteralPath $dllPath) {
            $fs = $null
            try {
                $fs = [System.IO.File]::Open($dllPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
            } catch {
                throw "SpireAdvisor.dll is currently locked by another process ($dllPath). Please close Slay the Spire 2 and any running advisor server, then try again."
            } finally {
                if ($fs) { $fs.Dispose() }
            }
        }
    }
}

function Invoke-Uninstall {
    param([string]$game_root, [string]$target_models_dir, [switch]$purge)
    $modTarget = Join-Path $game_root "mods\SpireAdvisor"
    if (Test-Path -LiteralPath $modTarget) {
        Assert-ModNotInUse -mod_dir $modTarget
        Remove-ItemWithHint -path $modTarget -recurse
        Write-Ok "Removed mod directory: $modTarget"
    } else {
        Write-Warn "Mod directory not found (already removed): $modTarget"
    }

    $defaultDataDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "SpireAdvisor" } else { "" }
    $defaultModelsDir = if ($defaultDataDir) { Join-Path $defaultDataDir "models" } else { "" }

    if ($purge) {
        $normTarget = if ($target_models_dir) { $target_models_dir.TrimEnd('\', '/') } else { "" }
        $normDefaultModels = if ($defaultModelsDir) { $defaultModelsDir.TrimEnd('\', '/') } else { "" }
        $isDefaultModelsTarget = (-not $normTarget) -or ($normDefaultModels -and ($normTarget -ieq $normDefaultModels))

        if ($isDefaultModelsTarget -and $defaultDataDir -and (Test-Path -LiteralPath $defaultDataDir)) {
            if ((Split-Path -Leaf $defaultDataDir) -ieq "SpireAdvisor") {
                Remove-ItemWithHint -path $defaultDataDir -recurse
                Write-Ok "Purged default data directory: $defaultDataDir"
            }
        }

        if ($target_models_dir -and (Test-Path -LiteralPath $target_models_dir)) {
            if (-not $isDefaultModelsTarget) {
                $removedCount = 0
                foreach ($pt in @(Get-ChildItem -LiteralPath $target_models_dir -Filter "*.pt" -File -ErrorAction SilentlyContinue)) {
                    Remove-ItemWithHint -path $pt.FullName
                    $removedCount++
                }
                $cfgFile = Join-Path $target_models_dir "SpireAdvisor.config.json"
                if (Test-Path -LiteralPath $cfgFile) {
                    Remove-ItemWithHint -path $cfgFile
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

function Expand-ZipSafely {
    param([string]$zip_path, [string]$dest_dir)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force -Path $dest_dir | Out-Null
    $destRoot = [System.IO.Path]::GetFullPath($dest_dir).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    $archive = [System.IO.Compression.ZipFile]::OpenRead($zip_path)
    try {
        foreach ($entry in $archive.Entries) {
            $rawName = $entry.FullName
            if ([string]::IsNullOrEmpty($rawName)) { continue }
            $normName = $rawName.Replace('\', '/')
            if ($normName.StartsWith("/") -or ($normName -match '^[A-Za-z]:') -or ($normName -match '(^|/)\.\.(/|$)')) {
                throw "Unsafe zip entry path rejected (possible Zip Slip): '$rawName'"
            }
            $unixMode = (($entry.ExternalAttributes -shr 16) -band 0xF000)
            if ($unixMode -eq 0xA000) {
                throw "Unsafe symlink entry in zip rejected: '$rawName'"
            }
            $targetPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($dest_dir, $normName))
            if ((-not $targetPath.StartsWith($destRoot, [System.StringComparison]::OrdinalIgnoreCase)) -and ($targetPath -ine $destRoot.TrimEnd('\', '/'))) {
                throw "Zip entry escapes destination directory: '$rawName'"
            }
            if ($normName.EndsWith("/")) {
                New-Item -ItemType Directory -Force -Path $targetPath | Out-Null
            } else {
                $parentDir = Split-Path -Parent $targetPath
                if ($parentDir -and (-not (Test-Path -LiteralPath $parentDir))) {
                    New-Item -ItemType Directory -Force -Path $parentDir | Out-Null
                }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $targetPath, $true)
            }
        }
    } finally {
        $archive.Dispose()
    }
}

function Install-ModFromZip {
    param([string]$zip_path, [string]$game_root, [string]$work_dir)
    $extractDir = Join-Path $work_dir "advisor_extract"
    if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force }
    Expand-ZipSafely -zip_path $zip_path -dest_dir $extractDir

    $dllFile = Get-ChildItem -LiteralPath $extractDir -Recurse -Filter "SpireAdvisor.dll" | Select-Object -First 1
    if (-not $dllFile) {
        throw "Invalid SpireAdvisor archive: SpireAdvisor.dll not found inside $zip_path"
    }
    $sourceModDir = $dllFile.DirectoryName
    if (-not (Test-Path -LiteralPath (Join-Path $sourceModDir "SpireAdvisor.json"))) {
        throw "Invalid SpireAdvisor archive: SpireAdvisor.json missing next to SpireAdvisor.dll"
    }

    $modsRoot = Join-Path $game_root "mods"
    if (-not (Test-Path -LiteralPath $modsRoot)) { New-Item -ItemType Directory -Force -Path $modsRoot | Out-Null }
    $targetModDir = Join-Path $modsRoot "SpireAdvisor"

    Assert-ModNotInUse -mod_dir $targetModDir

    $txId = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $stagingDir = Join-Path $modsRoot ("SpireAdvisor.staging_" + $txId)
    $oldDir = Join-Path $modsRoot ("SpireAdvisor.old_" + $txId)
    $preservedCfg = $false
    $preservedModels = $false

    try {
        Copy-Item -LiteralPath $sourceModDir -Destination $stagingDir -Recurse -Force

        if (Test-Path -LiteralPath $targetModDir) {
            $cfgPath = Join-Path $targetModDir "SpireAdvisor.config.json"
            if (Test-Path -LiteralPath $cfgPath) {
                Copy-Item -LiteralPath $cfgPath -Destination (Join-Path $stagingDir "SpireAdvisor.config.json") -Force
                $preservedCfg = $true
            }
            # Atomic rename: fails immediately without touching live files if any DLL/file is locked.
            Move-Item -LiteralPath $targetModDir -Destination $oldDir -Force
        }

        Move-Item -LiteralPath $stagingDir -Destination $targetModDir -Force

        if (Test-Path -LiteralPath $oldDir) {
            $oldModels = Join-Path $oldDir "models"
            if (Test-Path -LiteralPath $oldModels) {
                $destLocalModels = Join-Path $targetModDir "models"
                if (Test-Path -LiteralPath $destLocalModels) { Remove-Item -LiteralPath $destLocalModels -Recurse -Force }
                Move-Item -LiteralPath $oldModels -Destination $destLocalModels -Force
                $preservedModels = $true
            }
            Remove-Item -LiteralPath $oldDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        if ($preservedCfg) {
            Write-Ok "Preserved existing SpireAdvisor.config.json"
        }
        if ($preservedModels) {
            Write-Ok "Preserved existing mod-local models/ directory"
        }
    } catch {
        if ((Test-Path -LiteralPath $oldDir) -and (-not (Test-Path -LiteralPath $targetModDir))) {
            try { Move-Item -LiteralPath $oldDir -Destination $targetModDir -Force } catch {}
        }
        if (Test-Path -LiteralPath $stagingDir) {
            Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        throw
    }

    Write-Ok "Installed SpireAdvisor mod to: $targetModDir"
}

function Install-WeightsFromLocal {
    param([string]$local_path, [string]$target_models_dir, [string]$work_dir)
    if (-not (Test-Path -LiteralPath $local_path)) {
        throw "Local weights path not found: $local_path"
    }
    New-Item -ItemType Directory -Force -Path $target_models_dir | Out-Null

    $item = Get-Item -LiteralPath $local_path
    if ($item.PSIsContainer) {
        $pts = Get-ChildItem -LiteralPath $local_path -Filter "*.pt"
        if (-not $pts) { throw "No .pt files found in $local_path" }
        foreach ($pt in $pts) {
            Copy-Item -LiteralPath $pt.FullName -Destination (Join-Path $target_models_dir $pt.Name) -Force
            Write-Ok "Copied $($pt.Name)"
        }
    } elseif ($item.Extension -eq ".zip") {
        $wExtract = Join-Path $work_dir "weights_extract"
        if (Test-Path -LiteralPath $wExtract) { Remove-Item -LiteralPath $wExtract -Recurse -Force }
        Expand-ZipSafely -zip_path $local_path -dest_dir $wExtract
        $pts = Get-ChildItem -LiteralPath $wExtract -Recurse -Filter "*.pt"
        if (-not $pts) { throw "No .pt files found inside $local_path" }
        foreach ($pt in $pts) {
            Copy-Item -LiteralPath $pt.FullName -Destination (Join-Path $target_models_dir $pt.Name) -Force
            Write-Ok "Installed $($pt.Name)"
        }
    } elseif ($item.Extension -eq ".pt") {
        Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $target_models_dir $item.Name) -Force
        Write-Ok "Copied $($item.Name)"
    } else {
        throw "Unsupported -localweightspath format (expected .zip, .pt, or folder): $local_path"
    }
}

function Test-IsReparsePoint {
    param([string]$path)
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $false }
    try {
        $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        return (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
    } catch {
        return $true
    }
}

function Resolve-SafeCacheDir {
    param([string]$fallback_work_dir)
    $fallback = Join-Path $fallback_work_dir "cache"
    if ($env:LOCALAPPDATA -and (Test-Path -LiteralPath $env:LOCALAPPDATA) -and (-not (Test-IsReparsePoint -path $env:LOCALAPPDATA))) {
        $appRoot = Join-Path $env:LOCALAPPDATA "SpireAdvisor"
        $candidate = Join-Path $appRoot "cache"
        if ((-not (Test-IsReparsePoint -path $appRoot)) -and (-not (Test-IsReparsePoint -path $candidate))) {
            try {
                New-Item -ItemType Directory -Force -Path $candidate | Out-Null
                if ((-not (Test-IsReparsePoint -path $appRoot)) -and (-not (Test-IsReparsePoint -path $candidate))) {
                    return $candidate
                }
            } catch {}
        }
    }
    New-Item -ItemType Directory -Force -Path $fallback | Out-Null
    return $fallback
}

function Assert-DirectoryWritable {
    param([string]$target_path, [string]$hint)
    $probeDir = $target_path
    while ($probeDir -and (-not (Test-Path -LiteralPath $probeDir))) {
        $parent = Split-Path -Parent $probeDir
        if ($parent -eq $probeDir) { break }
        $probeDir = $parent
    }
    $errMsg = $null
    if (-not $probeDir -or (-not (Test-Path -LiteralPath $probeDir))) {
        $errMsg = (T "no_write_perm" @($target_path)) + "`n" + $hint
    } else {
        $probeFile = Join-Path $probeDir (".sa_write_test_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        try {
            [System.IO.File]::WriteAllText($probeFile, "")
            Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue
            return
        } catch {
            $errMsg = (T "no_write_perm" @($target_path)) + " ($($_.Exception.Message))`n" + $hint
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
    $srcNorm = [System.IO.Path]::GetFullPath($source_dir).TrimEnd('\', '/')
    $dstNorm = [System.IO.Path]::GetFullPath($target_dir).TrimEnd('\', '/')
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
        if ([System.IO.Path]::GetFullPath($f.FullName) -ieq [System.IO.Path]::GetFullPath($destFile)) {
            continue
        }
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
        Remove-ItemWithHint -path $f.FullName
    }
    $remaining = @(Get-ChildItem -LiteralPath $target_models_dir -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        Remove-Item -LiteralPath $target_models_dir -Force -ErrorAction SilentlyContinue
    }
    Write-Ok (T "uninstall_models_done" @($ptFiles.Count, $target_models_dir))
}

function Resolve-LocalScanDir {
    param([string]$script_root, [string]$temp_root, [string]$cwd_path)
    if ([string]::IsNullOrWhiteSpace($script_root)) { return "" }
    try {
        $normScript = [System.IO.Path]::GetFullPath($script_root).TrimEnd('\', '/')
        if ($temp_root) {
            $normTemp = [System.IO.Path]::GetFullPath($temp_root).TrimEnd('\', '/')
            if ($normScript.StartsWith($normTemp, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $cwd_path
            }
        }
        return $script_root
    } catch {
        return ""
    }
}

function Get-ZipArtifactKind {
    param([string]$zip_path)
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [System.IO.Compression.ZipFile]::OpenRead($zip_path)
        try {
            $hasPt = $false
            foreach ($entry in $archive.Entries) {
                $norm = $entry.FullName.Replace('\', '/')
                $leaf = $norm.Substring($norm.LastIndexOf('/') + 1)
                if ($leaf -ieq "SpireAdvisor.dll") { return "mod" }
                if ($leaf.EndsWith(".pt", [System.StringComparison]::OrdinalIgnoreCase)) { $hasPt = $true }
            }
            if ($hasPt) { return "weights" }
            return "other"
        } finally {
            $archive.Dispose()
        }
    } catch {
        return "other"
    }
}

function Find-LocalArtifacts {
    param([string]$scan_dir, [bool]$need_mod, [bool]$need_weights)
    $result = [PSCustomObject]@{
        ModZip         = ""
        ModLabel       = ""
        WeightsPath    = ""
        WeightsLabel   = ""
    }
    if ([string]::IsNullOrWhiteSpace($scan_dir) -or (-not (Test-Path -LiteralPath $scan_dir))) {
        return $result
    }
    $zips = @(Get-ChildItem -LiteralPath $scan_dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -ieq ".zip" } | Sort-Object LastWriteTime -Descending)
    $pts = @(Get-ChildItem -LiteralPath $scan_dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -ieq ".pt" } | Sort-Object Name)

    $modZips = New-Object System.Collections.Generic.List[object]
    $weightZips = New-Object System.Collections.Generic.List[object]
    foreach ($z in $zips) {
        $kind = Get-ZipArtifactKind -zip_path $z.FullName
        if ($kind -eq "mod") {
            $modZips.Add($z)
        } elseif ($kind -eq "weights") {
            $weightZips.Add($z)
        }
    }

    if ($need_mod -and $modZips.Count -gt 0) {
        $result.ModZip = $modZips[0].FullName
        $result.ModLabel = $modZips[0].Name
    }
    if ($need_weights) {
        if ($pts.Count -gt 0) {
            $names = @($pts | Select-Object -First 3 | ForEach-Object { $_.Name })
            $summary = $names -join ", "
            if ($pts.Count -gt 3) { $summary += ", ..." }
            $result.WeightsPath = $scan_dir
            $result.WeightsLabel = (T "local_found_pt_label" @($pts.Count, $summary))
        } elseif ($weightZips.Count -gt 0) {
            $result.WeightsPath = $weightZips[0].FullName
            $result.WeightsLabel = $weightZips[0].Name
        }
    }
    return $result
}

function Select-LocalArtifactsInteractive {
    param([string]$scan_dir, [bool]$need_mod, [bool]$need_weights)
    $found = Find-LocalArtifacts -scan_dir $scan_dir -need_mod $need_mod -need_weights $need_weights
    if ((-not $found.ModZip) -and (-not $found.WeightsPath)) {
        return $null
    }
    Write-Host ""
    Write-Step (T "local_found_title" @($scan_dir))
    if ($found.ModZip) { Write-Host "    Mod     : $($found.ModLabel)" }
    if ($found.WeightsPath) { Write-Host "    Weights : $($found.WeightsLabel)" }
    Write-Warn (T "local_found_warn")
    Write-Host (T "local_found_opt_use")
    Write-Host (T "local_found_opt_remote")
    $choice = (Read-Host (T "local_found_prompt")).Trim()
    if (-not $choice -or $choice -eq "1") {
        Write-Ok (T "local_found_using")
        return $found
    }
    Write-Ok (T "local_found_remote")
    return $null
}

# ==================== Main ====================
if ($mirror) { [void](Assert-ValidMirror -mirror_url $mirror) }
[void](Assert-ValidTag -tag_val $advisortag -param_name "-advisortag")
[void](Assert-ValidTag -tag_val $weightstag -param_name "-weightstag")

$defaultModelsDir = Join-Path $env:LOCALAPPDATA "SpireAdvisor\models"
$resolvedModelsDir = if ($modelsdir) { $modelsdir } else { $defaultModelsDir }

Write-Step (T "locating_game")
$resolvedGameDir = Find-Sts2GameDir -explicit_dir $gamedir
Write-Ok (T "game_dir" @($resolvedGameDir))

if ($uninstall) {
    Invoke-Uninstall -game_root $resolvedGameDir -target_models_dir $resolvedModelsDir -purge:$purgedata
    return
}

$normalizedRoles = @($roles | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ } | ForEach-Object { Assert-ValidRoleName -role_val $_ })

$advRelease = $null
$advAsset = $null
$targetModVersion = $null
$expectedGameVer = $null
$checksumManifest = $null

$needLocalModScan = (-not $yes) -and (-not $localadvisorzip)
$needLocalWeightsScan = (-not $yes) -and (-not ($normalizedRoles -contains "none")) -and (-not $localweightspath)
if ($needLocalModScan -or $needLocalWeightsScan) {
    $scanDir = Resolve-LocalScanDir -script_root $PSScriptRoot -temp_root $env:TEMP -cwd_path (Get-Location).Path
    if ($scanDir) {
        $chosenLocal = Select-LocalArtifactsInteractive -scan_dir $scanDir -need_mod $needLocalModScan -need_weights $needLocalWeightsScan
        if ($null -ne $chosenLocal) {
            if ($chosenLocal.ModZip) { $localadvisorzip = $chosenLocal.ModZip }
            if ($chosenLocal.WeightsPath) { $localweightspath = $chosenLocal.WeightsPath }
        }
    }
}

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
    Write-Warn (T "offline_advisor_warn" @($localadvisorzip))
    if (-not (Test-Path -LiteralPath $localadvisorzip)) { throw "localadvisorzip not found: $localadvisorzip" }
    $leaf = Split-Path -Leaf $localadvisorzip
    if ($leaf -match 'SpireAdvisor-v([^-]+)-STS2-(v\d+\.\d+\.\d+)') {
        $targetModVersion = $Matches[1]
        $expectedGameVer = $Matches[2]
    }
}

if (-not (Assert-GameVersion -game_root $resolvedGameDir -expected_version $expectedGameVer)) { return }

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
        "5" {
            $doPurge = Confirm-PurgeData -explicit_purge:$purgedata -non_interactive:$yes
            Invoke-Uninstall -game_root $resolvedGameDir -target_models_dir $resolvedModelsDir -purge:$doPurge
            return
        }
        default { Write-Warn (T "menu_invalid"); return }
    }
}

$existingModDir = Join-Path $resolvedGameDir "mods\SpireAdvisor"
if ((-not $force) -and (-not $yes) -and (-not ($modOk -and $weightsOk)) -and (Test-Path -LiteralPath $existingModDir)) {
    Write-Host ""
    Write-Host (T "partial_detected") -ForegroundColor Yellow
    Write-Host (T "partial_menu_1")
    Write-Host (T "partial_menu_2")
    Write-Host (T "partial_menu_3")
    $pChoice = (Read-Host (T "partial_menu_prompt")).Trim()
    if (-not $pChoice) { $pChoice = "1" }
    switch ($pChoice) {
        "1" { }
        "2" {
            $doPurge = Confirm-PurgeData -explicit_purge:$purgedata -non_interactive:$yes
            Invoke-Uninstall -game_root $resolvedGameDir -target_models_dir $resolvedModelsDir -purge:$doPurge
            return
        }
        "3" { Write-Ok (T "menu_keep"); return }
        default { Write-Warn (T "menu_invalid"); return }
    }
}

if ($force -or (-not $modOk)) {
    $modDirCheck = Join-Path $resolvedGameDir "mods\SpireAdvisor"
    $checkTarget = if (Test-Path -LiteralPath $modDirCheck) { $modDirCheck } else { Join-Path $resolvedGameDir "mods" }
    Assert-DirectoryWritable -target_path $checkTarget -hint (T "hint_gamedir_perm")
    Assert-ModNotInUse -mod_dir $modDirCheck
}
if ((-not ($normalizedRoles -contains "none")) -and ($force -or (-not $weightsOk))) {
    Assert-DirectoryWritable -target_path $resolvedModelsDir -hint (T "hint_modelsdir_perm")
}

$workDir = Join-Path $env:TEMP ("SpireAdvisorInstaller_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Force -Path $workDir | Out-Null
$cacheDir = Resolve-SafeCacheDir -fallback_work_dir $workDir

try {
    # 1. Install or skip Mod
    if ((-not $force) -and $modOk) {
        Write-Ok (T "skip_mod_step" @($targetModVersion))
    } else {
        if ((Test-Path -LiteralPath (Join-Path $resolvedGameDir "mods\SpireAdvisor")) -and (-not $force)) {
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
        Write-Warn (T "offline_weights_warn" @($localweightspath))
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
                $prefix = [regex]::Escape($role.ToUpperInvariant())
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
                # Clean up older weight files for the same role to prevent disk bloat and stale-model loading.
                foreach ($oldPt in @(Get-ChildItem -LiteralPath $resolvedModelsDir -Filter "*.pt" -File -ErrorAction SilentlyContinue)) {
                    if (($oldPt.Name -match "^$prefix-.*\.pt$") -and ($oldPt.Name -ine $safeRoleName)) {
                        Remove-Item -LiteralPath $oldPt.FullName -Force -ErrorAction SilentlyContinue
                        Write-Ok "Removed outdated weight file: $($oldPt.Name)"
                    }
                }
            }
        }
    }

    # Clean up stale cached release archives after successful install.
    if (Test-Path -LiteralPath $cacheDir) {
        $keepAdvZip = if ($advAsset -and $advAsset.name) { [string]$advAsset.name } else { "" }
        $keepPackZip = if ($safePackName) { [string]$safePackName } else { "" }
        foreach ($cached in @(Get-ChildItem -LiteralPath $cacheDir -Filter "*.zip" -File -ErrorAction SilentlyContinue)) {
            if (($cached.Name -match '^SpireAdvisor-v.*\.zip$') -and ($cached.Name -ine $keepAdvZip)) {
                Remove-Item -LiteralPath $cached.FullName -Force -ErrorAction SilentlyContinue
            } elseif (($cached.Name -match '^STS2-.*\.zip$') -and ($cached.Name -ine $keepPackZip)) {
                Remove-Item -LiteralPath $cached.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    }

    Write-Host ""
    Write-Ok (T "install_done")
    Write-Host "    Mod path   : $(Join-Path $resolvedGameDir 'mods\SpireAdvisor')"
    Write-Host "    Models path: $resolvedModelsDir"
    $normResolvedModels = $resolvedModelsDir.TrimEnd('\', '/')
    $normDefaultModels = $defaultModelsDir.TrimEnd('\', '/')
    $normModLocalModels = ([System.IO.Path]::Combine($resolvedGameDir, "mods\SpireAdvisor\models")).TrimEnd('\', '/')
    if (($normResolvedModels -ine $normDefaultModels) -and ($normResolvedModels -ine $normModLocalModels)) {
        Write-Warn "Custom models directory selected ($resolvedModelsDir). Ensure SpireAdvisor in-game settings or SpireAdvisor.config.json points to this path."
    }
    Write-Host "    $(T 'next_step')"
} finally {
    try {
        if ([System.IO.Directory]::Exists($workDir)) {
            [System.IO.Directory]::Delete($workDir, $true)
        }
    } catch {}
}
