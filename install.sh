#!/bin/sh
# One-click release installer / updater / uninstaller for SpireAdvisor & SpireNet (macOS & Linux).
# Downloads official prebuilt releases from YuuLuo/spire-advisor and YuuLuo/spirenet,
# verifies SHA-256 checksums, checks game version, and installs without touching other mods.
set -eu

GAME_DIR=""
MODELS_DIR=""
MODELS_DIR_EXPLICIT=0
ROLES="all"
ADVISOR_TAG="latest"
WEIGHTS_TAG="latest"
MIRROR=""
LOCAL_ADVISOR_ZIP=""
LOCAL_WEIGHTS_PATH=""
LANG_OPT=""
FORCE=0
SKIP_VERSION_CHECK=0
UNINSTALL=0
PURGE_DATA=0
YES=0

usage() {
    cat <<'EOF'
Usage: install.sh [options]

Options:
  --gamedir PATH           Path to SlayTheSpire2.app (macOS) or game folder (Linux)
  --modelsdir PATH         Target directory for .pt weights
  --roles LIST             Comma-separated roles (all, none, ironclad,silent,defect,regent,necrobinder,fool)
  --advisortag TAG         SpireAdvisor release tag (default: latest)
  --weightstag TAG         SpireNet release tag (default: latest)
  --mirror PREFIX          Optional GitHub download mirror prefix (e.g. https://gh-proxy.com/)
  --localadvisorzip PATH   Offline SpireAdvisor release zip
  --localweightspath PATH  Offline weights zip, .pt file, or folder
  --lang zh|en             UI language (default: auto-detect)
  --force                  Force reinstall / redownload even if already up to date
  --skipversioncheck       Skip release_info.json version verification
  --uninstall              Uninstall SpireAdvisor mod
  --purgedata              With --uninstall, also remove models/config directory
  -y, --yes                Non-interactive mode
  -h, --help               Show this help
EOF
}

require_arg() {
    if [ "$2" -lt 2 ]; then
        echo "Error: missing value for $1" >&2
        exit 2
    fi
}

while [ $# -gt 0 ]; do
    case "$1" in
        --gamedir) require_arg "$1" "$#"; GAME_DIR="$2"; shift 2 ;;
        --modelsdir) require_arg "$1" "$#"; MODELS_DIR="$2"; MODELS_DIR_EXPLICIT=1; shift 2 ;;
        --roles) require_arg "$1" "$#"; ROLES="$2"; shift 2 ;;
        --advisortag) require_arg "$1" "$#"; ADVISOR_TAG="$2"; shift 2 ;;
        --weightstag) require_arg "$1" "$#"; WEIGHTS_TAG="$2"; shift 2 ;;
        --mirror) require_arg "$1" "$#"; MIRROR="$2"; shift 2 ;;
        --localadvisorzip) require_arg "$1" "$#"; LOCAL_ADVISOR_ZIP="$2"; shift 2 ;;
        --localweightspath) require_arg "$1" "$#"; LOCAL_WEIGHTS_PATH="$2"; shift 2 ;;
        --lang) require_arg "$1" "$#"; LANG_OPT="$2"; shift 2 ;;
        --force) FORCE=1; shift 1 ;;
        --skipversioncheck) SKIP_VERSION_CHECK=1; shift 1 ;;
        --uninstall) UNINSTALL=1; shift 1 ;;
        --purgedata) PURGE_DATA=1; shift 1 ;;
        -y|--yes) YES=1; shift 1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

OS_NAME=$(uname -s)

resolve_lang() {
    if [ "$LANG_OPT" = "zh" ] || [ "$LANG_OPT" = "en" ]; then
        printf '%s' "$LANG_OPT"
        return
    fi
    locale_val="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
    case "$locale_val" in
        zh*|ZH*) printf 'zh'; return ;;
    esac
    if [ "$OS_NAME" = "Darwin" ] && command -v defaults >/dev/null 2>&1; then
        apple_lang=$(defaults read -g AppleLanguages 2>/dev/null | tr -d ' \n()' | cut -d',' -f1 || true)
        case "$apple_lang" in
            \"zh*|zh*) printf 'zh'; return ;;
        esac
    fi
    printf 'en'
}

UI_LANG=$(resolve_lang)

is_piped_script() {
    [ ! -t 0 ] || return 1
    case "${0##*/}" in
        sh|dash|bash|ash|zsh|ksh|-*) return 0 ;;
    esac
    [ ! -f "$0" ]
}

read_prompt() {
    READ_INPUT=""
    if [ -t 0 ]; then
        read -r READ_INPUT || return 1
        return 0
    fi
    if is_piped_script; then
        if ( : < /dev/tty ) 2>/dev/null; then
            read -r READ_INPUT < /dev/tty || return 1
            return 0
        fi
        return 1
    fi
    read -r READ_INPUT || return 1
    return 0
}

if [ "$YES" -eq 0 ] && is_piped_script && ! ( : < /dev/tty ) 2>/dev/null; then
    YES=1
fi

msg() {
    key="$1"
    if [ "$UI_LANG" = "zh" ]; then
        case "$key" in
            already_installed) printf '检测到 SpireAdvisor (%s) 及模型权重均已安装且是最新版：\n' "${2:-}" ;;
            menu_1) printf '  [1] 保持现状并退出（推荐，直接按回车即可）\n' ;;
            menu_2) printf '  [2] 强制重新安装 / 修复（如遇异常或闪退可选此项）\n' ;;
            menu_3) printf '  [3] 移动模型目录（迁移到用户目录 / 游戏目录 / 自定义目录）\n' ;;
            menu_4) printf '  [4] 仅卸载模型（保留游戏 Mod）\n' ;;
            menu_5) printf '  [5] 卸载 SpireAdvisor\n' ;;
            menu_prompt) printf '请输入选项 [1-5，默认 1]: ' ;;
            menu_keep) printf '[OK] 已保持现状，未做改动。\n' ;;
            menu_invalid) printf '[WARN] 无效选项，已退出。\n' ;;
            mod_up_to_date) printf '[OK] Mod 已是最新版本 (%s) 且文件完整。\n' "${2:-}" ;;
            skip_mod) printf '[OK] 跳过 Mod 覆盖（已是最新 %s）。\n' "${2:-}" ;;
            skip_weights) printf '[OK] 跳过权重下载（本地 .pt 均已通过校验）。\n' ;;
            repairing_mod) printf '[WARN] 检测到本地 Mod 文件不完整或版本过旧，将自动修复/升级...\n' ;;
            uninstall_done) printf '[OK] SpireAdvisor 已卸载。\n' ;;
            no_write_perm) printf '[ERROR] 目录无写入权限: %s\n' "${2:-}" >&2 ;;
            hint_gamedir_perm) printf '提示：请检查游戏目录权限，或确认游戏未被只读锁定。\n' >&2 ;;
            hint_modelsdir_perm) printf '提示：请检查目录权限，或通过 --modelsdir 指定其他可写目录。\n' >&2 ;;
            models_dir_title) printf '\n请选择模型权重 (.pt) 安装目录：\n' ;;
            models_dir_1) printf '  [1] 默认用户目录（推荐，直接按回车即可）: %s\n' "${2:-}" ;;
            models_dir_2) printf '  [2] 游戏 Mod 目录内: %s\n' "${2:-}" ;;
            models_dir_3) printf '  [3] 自定义目录（手动输入或拖入文件夹）\n' ;;
            models_dir_prompt) printf '请输入选项 [1-3，默认 1]: ' ;;
            models_dir_input) printf '请输入或拖入模型安装目录路径: ' ;;
            models_dir_empty) printf '[ERROR] 未输入有效的模型目录路径。\n' >&2 ;;
            models_dir_invalid) printf '[ERROR] 无效的模型目录选项: %s\n' "${2:-}" >&2 ;;
            move_target_title) printf '\n请选择模型移动的目标目录：\n' ;;
            move_same_dir) printf '[WARN] 目标目录与当前目录相同，无需移动。\n' ;;
            move_no_models) printf '[WARN] 在目录中未找到 .pt 模型文件: %s\n' "${2:-}" ;;
            move_done) printf '[OK] 已移动 %s 个模型文件: %s -> %s\n' "${2:-}" "${3:-}" "${4:-}" ;;
            found_existing_models) printf '检测到 %s 已有 %s 个模型文件，是否直接移动到 %s（跳过重新下载）？[Y/n]: ' "${2:-}" "${3:-}" "${4:-}" ;;
            models_not_found) printf '[WARN] 未在 %s 找到可卸载的模型文件。\n' "${2:-}" ;;
            uninstall_models_done) printf '[OK] 已卸载 %s 个模型文件（目录: %s），游戏 Mod 已保留。\n' "${2:-}" "${3:-}" ;;
            offline_advisor_warn) printf '[WARN] 使用本地离线 Mod 压缩包（已跳过云端签名与 SHA-256 校验），请确保文件来自官方可信渠道: %s\n' "${2:-}" ;;
            offline_weights_warn) printf '[WARN] 使用本地离线权重路径（已跳过云端签名与 SHA-256 校验），请确保文件来自官方可信渠道: %s\n' "${2:-}" ;;
            version_unknown_skip) printf '[WARN] 无法从 Mod 包名识别目标游戏版本，已跳过自动版本校验。\n' ;;
            version_mismatch_title) printf '[WARN] 游戏版本与当前 Mod 不一致（当前游戏: %s，Mod 适配: %s）。请关注原作者更新公告。\n' "${2:-}" "${3:-}" ;;
            version_mismatch_opt_cancel) printf '  [1] 取消安装（推荐，直接按回车）\n' ;;
            version_mismatch_opt_anyway) printf '  [2] 仍要安装旧版本（不推荐）\n' ;;
            version_mismatch_prompt) printf '请输入选项 [1-2，默认 1]: ' ;;
            version_mismatch_risk) printf '[WARN] 风险提示：在游戏版本 %s 上强行安装适配 %s 的旧版本 Mod，可能导致 Mod 无法加载、游戏报错、闪退、存档异常或建议失准等风险。\n' "${2:-}" "${3:-}" ;;
            version_mismatch_opt_confirm) printf '  [2] 确定安装\n' ;;
            version_mismatch_confirm_prompt) printf '请再次确认 [1-2，默认 1]: ' ;;
            version_mismatch_cancelled) printf '[OK] 已取消安装，未做任何改动。请关注原作者更新公告。\n' ;;
            version_mismatch_confirmed) printf '[WARN] 用户已二次确认强行安装旧版本 Mod（游戏: %s，Mod 适配: %s）。\n' "${2:-}" "${3:-}" ;;
            local_found_title) printf '\n==> 检测到脚本同目录 (%s) 存在本地文件：\n' "${2:-}" ;;
            local_found_warn) printf '    [WARN] 提示：使用本地文件将跳过云端签名与 SHA-256 校验，请确保文件来自官方可信渠道。\n' ;;
            local_found_opt_use) printf '  [1] 使用上述本地文件安装（跳过下载，推荐，直接按回车）\n' ;;
            local_found_opt_remote) printf '  [2] 仍从远程下载最新官方版本\n' ;;
            local_found_prompt) printf '请输入选项 [1-2，默认 1]: ' ;;
            local_found_using) printf '    [OK] 已选择使用本地文件进行安装。\n' ;;
            local_found_remote) printf '    [OK] 已选择从远程下载。\n' ;;
            local_found_pt_label) printf '%s 个 .pt 文件 (%s)' "${2:-}" "${3:-}" ;;
        esac
    else
        case "$key" in
            already_installed) printf 'SpireAdvisor (%s) and model weights are already installed and up to date:\n' "${2:-}" ;;
            menu_1) printf '  [1] Keep current installation and exit (recommended, press Enter)\n' ;;
            menu_2) printf '  [2] Force reinstall / repair (choose this if experiencing issues)\n' ;;
            menu_3) printf '  [3] Move models directory (to user dir / game dir / custom dir)\n' ;;
            menu_4) printf '  [4] Uninstall models only (keep game mod)\n' ;;
            menu_5) printf '  [5] Uninstall SpireAdvisor\n' ;;
            menu_prompt) printf 'Choose an option [1-5, default 1]: ' ;;
            menu_keep) printf '[OK] Kept existing installation without changes.\n' ;;
            menu_invalid) printf '[WARN] Invalid choice, exiting.\n' ;;
            mod_up_to_date) printf '[OK] Mod is already up to date (%s) and intact.\n' "${2:-}" ;;
            skip_mod) printf '[OK] Skipped mod reinstall (already on %s).\n' "${2:-}" ;;
            skip_weights) printf '[OK] Skipped weights download (all local .pt files verified).\n' ;;
            repairing_mod) printf '[WARN] Detected incomplete or outdated local mod files; repairing/upgrading...\n' ;;
            uninstall_done) printf '[OK] SpireAdvisor uninstalled.\n' ;;
            no_write_perm) printf '[ERROR] No write permission for directory: %s\n' "${2:-}" >&2 ;;
            hint_gamedir_perm) printf 'Hint: Check game folder permissions or ensure it is not read-only.\n' >&2 ;;
            hint_modelsdir_perm) printf 'Hint: Check folder permissions or pass --modelsdir to specify another writable path.\n' >&2 ;;
            models_dir_title) printf '\nChoose installation directory for model weights (.pt):\n' ;;
            models_dir_1) printf '  [1] Default user directory (recommended, press Enter): %s\n' "${2:-}" ;;
            models_dir_2) printf '  [2] Inside game mod folder: %s\n' "${2:-}" ;;
            models_dir_3) printf '  [3] Custom directory (type or drag-and-drop folder)\n' ;;
            models_dir_prompt) printf 'Choose an option [1-3, default 1]: ' ;;
            models_dir_input) printf 'Enter or drag-and-drop models directory path: ' ;;
            models_dir_empty) printf '[ERROR] No valid models directory path entered.\n' >&2 ;;
            models_dir_invalid) printf '[ERROR] Invalid models directory option: %s\n' "${2:-}" >&2 ;;
            move_target_title) printf '\nChoose target directory to move model weights (.pt) to:\n' ;;
            move_same_dir) printf '[WARN] Target directory is the same as the current directory; nothing to move.\n' ;;
            move_no_models) printf '[WARN] No .pt model files found in: %s\n' "${2:-}" ;;
            move_done) printf '[OK] Moved %s model file(s): %s -> %s\n' "${2:-}" "${3:-}" "${4:-}" ;;
            found_existing_models) printf 'Found %s existing model file(s) in %s. Move them to %s (skip re-download)? [Y/n]: ' "${2:-}" "${3:-}" "${4:-}" ;;
            models_not_found) printf '[WARN] No model files found to uninstall in: %s\n' "${2:-}" ;;
            uninstall_models_done) printf '[OK] Uninstalled %s model file(s) from %s (game mod kept).\n' "${2:-}" "${3:-}" ;;
            offline_advisor_warn) printf '[WARN] Using local offline mod archive (cloud signature & SHA-256 verification skipped); ensure it comes from a trusted source: %s\n' "${2:-}" ;;
            offline_weights_warn) printf '[WARN] Using local offline weights path (cloud signature & SHA-256 verification skipped); ensure it comes from a trusted source: %s\n' "${2:-}" ;;
            version_unknown_skip) printf '[WARN] Could not determine target game version from Mod archive name; skipping automatic version check.\n' ;;
            version_mismatch_title) printf '[WARN] Game version mismatch (Game: %s, Mod expects: %s). Please check the original author'\''s update announcements.\n' "${2:-}" "${3:-}" ;;
            version_mismatch_opt_cancel) printf '  [1] Cancel installation (recommended, press Enter)\n' ;;
            version_mismatch_opt_anyway) printf '  [2] Install older version anyway (not recommended)\n' ;;
            version_mismatch_prompt) printf 'Choose an option [1-2, default 1]: ' ;;
            version_mismatch_risk) printf '[WARN] Risk warning: Installing an older Mod built for %s on game version %s may cause the Mod to fail to load, errors, crashes, save issues, or inaccurate advice.\n' "${2:-}" "${3:-}" ;;
            version_mismatch_opt_confirm) printf '  [2] Confirm install\n' ;;
            version_mismatch_confirm_prompt) printf 'Confirm again [1-2, default 1]: ' ;;
            version_mismatch_cancelled) printf '[OK] Installation cancelled without changes. Please check the original author'\''s update announcements.\n' ;;
            version_mismatch_confirmed) printf '[WARN] User confirmed installing older Mod version despite mismatch (Game: %s, Mod expects: %s).\n' "${2:-}" "${3:-}" ;;
            local_found_title) printf '\n==> Detected local file(s) next to the script (%s):\n' "${2:-}" ;;
            local_found_warn) printf '    [WARN] Note: Using local files skips cloud signature and SHA-256 verification. Ensure they come from a trusted official source.\n' ;;
            local_found_opt_use) printf '  [1] Use these local file(s) to install (skip download, recommended, press Enter)\n' ;;
            local_found_opt_remote) printf '  [2] Still download the latest official release remotely\n' ;;
            local_found_prompt) printf 'Choose an option [1-2, default 1]: ' ;;
            local_found_using) printf '    [OK] Using local file(s) for installation.\n' ;;
            local_found_remote) printf '    [OK] Downloading remotely instead.\n' ;;
            local_found_pt_label) printf '%s .pt file(s) (%s)' "${2:-}" "${3:-}" ;;
        esac
    fi
}

if [ "$OS_NAME" = "Darwin" ]; then
    DEFAULT_MODELS_DIR="$HOME/Library/Application Support/SpireAdvisor/models"
else
    DEFAULT_MODELS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/SpireAdvisor/models"
fi
if [ -z "$MODELS_DIR" ]; then
    MODELS_DIR="$DEFAULT_MODELS_DIR"
fi

assert_dir_writable() {
    target_path="$1"
    hint_key="$2"
    probe="$target_path"
    while [ -n "$probe" ] && [ ! -e "$probe" ]; do
        parent=$(dirname -- "$probe")
        [ "$parent" != "$probe" ] || break
        probe="$parent"
    done
    if [ -z "$probe" ] || [ ! -d "$probe" ] || [ ! -w "$probe" ]; then
        msg no_write_perm "$target_path"
        msg "$hint_key"
        exit 1
    fi
    if ! probe_file=$(mktemp "$probe/.sa_write_test.XXXXXX" 2>/dev/null); then
        msg no_write_perm "$target_path"
        msg "$hint_key"
        exit 1
    fi
    rm -f -- "$probe_file"
}

normalize_user_path() {
    raw="$1"
    trimmed=$(printf '%s' "$raw" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^["'\'']//' -e 's/["'\'']$//' -e 's/\\ / /g' -e 's:/*$::')
    # shellcheck disable=SC2088
    case "$trimmed" in
        "~/"*) trimmed="$HOME/${trimmed#~/}" ;;
    esac
    printf '%s' "$trimmed"
}

select_models_dir_interactive() {
    default_dir="$1"
    mod_local_dir="$2"
    title_key="${3:-models_dir_title}"
    msg "$title_key"
    msg models_dir_1 "$default_dir"
    msg models_dir_2 "$mod_local_dir"
    msg models_dir_3
    msg models_dir_prompt
    if ! read_prompt; then
        SELECTED_MODELS_DIR="$default_dir"
        return
    fi
    CHOICE=$(printf '%s' "$READ_INPUT" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    if [ -z "$CHOICE" ] || [ "$CHOICE" = "1" ]; then
        SELECTED_MODELS_DIR="$default_dir"
        return
    fi
    if [ "$CHOICE" = "2" ]; then
        SELECTED_MODELS_DIR="$mod_local_dir"
        return
    fi
    if [ "$CHOICE" = "3" ]; then
        msg models_dir_input
        if ! read_prompt; then
            CUSTOM_RAW=""
        else
            CUSTOM_RAW="$READ_INPUT"
        fi
        CUSTOM_PATH=$(normalize_user_path "$CUSTOM_RAW")
        if [ -z "$CUSTOM_PATH" ]; then
            msg models_dir_empty
            exit 1
        fi
        SELECTED_MODELS_DIR="$CUSTOM_PATH"
        return
    fi
    DIRECT_PATH=$(normalize_user_path "$CHOICE")
    case "$DIRECT_PATH" in
        /*) SELECTED_MODELS_DIR="$DIRECT_PATH"; return ;;
    esac
    msg models_dir_invalid "$CHOICE"
    exit 1
}

count_pt_files() {
    dir_p="$1"
    [ -d "$dir_p" ] || { printf '0'; return; }
    find "$dir_p" -maxdepth 1 -type f -name "*.pt" 2>/dev/null | wc -l | tr -d ' '
}

same_dir_path() {
    dir_a="$1"
    dir_b="$2"
    [ "${dir_a%/}" = "${dir_b%/}" ] && return 0
    [ -d "$dir_a" ] && [ -d "$dir_b" ] || return 1
    real_a=$(CDPATH='' cd -P -- "$dir_a" 2>/dev/null && pwd -P) || return 1
    real_b=$(CDPATH='' cd -P -- "$dir_b" 2>/dev/null && pwd -P) || return 1
    [ "$real_a" = "$real_b" ] && return 0
    low_a=$(printf '%s' "$real_a" | tr '[:upper:]' '[:lower:]')
    low_b=$(printf '%s' "$real_b" | tr '[:upper:]' '[:lower:]')
    if [ "$low_a" = "$low_b" ]; then
        ino_a=$(ls -id -- "$real_a" 2>/dev/null | awk '{print $1}')
        ino_b=$(ls -id -- "$real_b" 2>/dev/null | awk '{print $1}')
        [ -n "$ino_a" ] && [ "$ino_a" = "$ino_b" ] && return 0
    fi
    return 1
}

move_models_dir() {
    src_dir="${1%/}"
    dst_dir="${2%/}"
    if same_dir_path "$src_dir" "$dst_dir"; then
        msg move_same_dir
        return
    fi
    pt_count=$(count_pt_files "$src_dir")
    if [ "$pt_count" -eq 0 ]; then
        msg move_no_models "$src_dir"
        return
    fi
    assert_dir_writable "$dst_dir" hint_modelsdir_perm
    mkdir -p -- "$dst_dir"
    if same_dir_path "$src_dir" "$dst_dir"; then
        msg move_same_dir
        return
    fi
    moved=0
    for f in "$src_dir"/*.pt; do
        [ -f "$f" ] || continue
        fname=$(basename -- "$f")
        dest_f="$dst_dir/$fname"
        cp -f -- "$f" "$dest_f"
        src_sz=$(wc -c < "$f" | tr -d ' ')
        dst_sz=$(wc -c < "$dest_f" | tr -d ' ')
        if [ "$src_sz" != "$dst_sz" ]; then
            echo "Error: size mismatch after copying $fname to $dst_dir" >&2
            exit 1
        fi
        rm -f -- "$f"
        moved=$((moved + 1))
    done
    rmdir -- "$src_dir" 2>/dev/null || true
    msg move_done "$moved" "$src_dir" "$dst_dir"
}

uninstall_models_only() {
    target_dir="${1%/}"
    pt_count=$(count_pt_files "$target_dir")
    if [ "$pt_count" -eq 0 ]; then
        msg models_not_found "$target_dir"
        return
    fi
    for f in "$target_dir"/*.pt; do
        [ -f "$f" ] || continue
        rm -f -- "$f"
    done
    rmdir -- "$target_dir" 2>/dev/null || true
    msg uninstall_models_done "$pt_count" "$target_dir"
}

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum -- "$1" | awk '{print tolower($1)}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 -- "$1" | awk '{print tolower($1)}'
    else
        echo "Error: neither sha256sum nor shasum found." >&2
        exit 1
    fi
}

detect_game_dir() {
    if [ -n "$GAME_DIR" ]; then
        printf '%s\n' "$GAME_DIR"
        return
    fi
    if [ "$OS_NAME" = "Darwin" ]; then
        steam_roots="$HOME/Library/Application Support/Steam"
    else
        steam_roots="$HOME/.local/share/Steam
$HOME/.steam/steam
$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam"
    fi

    old_ifs="$IFS"
    IFS='
'
    for sroot in $steam_roots; do
        [ -d "$sroot" ] || continue
        if [ "$OS_NAME" = "Darwin" ]; then
            cand="$sroot/steamapps/common/Slay the Spire 2/SlayTheSpire2.app"
            if [ -d "$cand/Contents/MacOS" ]; then
                IFS="$old_ifs"
                printf '%s\n' "$cand"
                return
            fi
        else
            cand="$sroot/steamapps/common/Slay the Spire 2"
            if [ -f "$cand/release_info.json" ]; then
                IFS="$old_ifs"
                printf '%s\n' "$cand"
                return
            fi
        fi

        vdf="$sroot/steamapps/libraryfolders.vdf"
        if [ -f "$vdf" ]; then
            lib_paths=$(awk -F'"' '/"path"/ { print $4 }' "$vdf" | sed 's|\\\\|/|g' || true)
            for lpath in $lib_paths; do
                [ -n "$lpath" ] || continue
                if [ "$OS_NAME" = "Darwin" ]; then
                    cand="$lpath/steamapps/common/Slay the Spire 2/SlayTheSpire2.app"
                    if [ -d "$cand/Contents/MacOS" ]; then
                        IFS="$old_ifs"
                        printf '%s\n' "$cand"
                        return
                    fi
                else
                    cand="$lpath/steamapps/common/Slay the Spire 2"
                    if [ -f "$cand/release_info.json" ]; then
                        IFS="$old_ifs"
                        printf '%s\n' "$cand"
                        return
                    fi
                fi
            done
        fi
    done
    IFS="$old_ifs"

    if [ "$YES" -eq 0 ] && [ -t 0 ]; then
        if [ "$UI_LANG" = "zh" ]; then
            printf '未能自动定位《杀戮尖塔2》，请输入或拖入游戏目录路径: ' >&2
        else
            printf 'Could not auto-detect Slay the Spire 2. Enter or drag-and-drop game folder path: ' >&2
        fi
        if read_prompt; then
            entered=$(strip_quotes "$READ_INPUT")
            if [ -n "$entered" ] && [ -d "$entered" ]; then
                printf '%s\n' "$entered"
                return
            fi
        fi
    fi

    echo "Error: could not auto-detect Slay the Spire 2. Pass --gamedir explicitly." >&2
    exit 1
}

GAME_ROOT=$(detect_game_dir)
if [ "$OS_NAME" = "Darwin" ] && [ -d "$GAME_ROOT/Contents/MacOS" ]; then
    MODS_DIR="$GAME_ROOT/Contents/MacOS/mods"
    RELEASE_INFO="$GAME_ROOT/Contents/Resources/release_info.json"
else
    MODS_DIR="$GAME_ROOT/mods"
    RELEASE_INFO="$GAME_ROOT/release_info.json"
fi

do_uninstall() {
    TARGET_MOD="$MODS_DIR/SpireAdvisor"
    if [ -d "$TARGET_MOD" ]; then
        rm -rf -- "$TARGET_MOD"
        echo "[OK] Removed $TARGET_MOD"
    else
        echo "[WARN] Not found: $TARGET_MOD"
    fi
    if [ "$PURGE_DATA" -eq 1 ]; then
        DEFAULT_DATA_DIR=$(dirname -- "$DEFAULT_MODELS_DIR")
        norm_target="${MODELS_DIR%/}"
        norm_default_models="${DEFAULT_MODELS_DIR%/}"
        if [ -z "$norm_target" ] || [ "$norm_target" = "$norm_default_models" ]; then
            if [ -n "$DEFAULT_DATA_DIR" ] && [ -d "$DEFAULT_DATA_DIR" ] && [ "$(basename -- "$DEFAULT_DATA_DIR")" = "SpireAdvisor" ]; then
                rm -rf -- "$DEFAULT_DATA_DIR"
                echo "[OK] Purged $DEFAULT_DATA_DIR"
            fi
        elif [ -d "$norm_target" ]; then
            removed_count=0
            for f in "$norm_target"/*.pt; do
                [ -f "$f" ] || continue
                rm -f -- "$f"
                removed_count=$((removed_count + 1))
            done
            if [ -f "$norm_target/SpireAdvisor.config.json" ]; then
                rm -f -- "$norm_target/SpireAdvisor.config.json"
                removed_count=$((removed_count + 1))
            fi
            rmdir -- "$norm_target" 2>/dev/null || true
            parent_dir=$(dirname -- "$norm_target")
            if [ "$(basename -- "$parent_dir")" = "SpireAdvisor" ]; then
                rmdir -- "$parent_dir" 2>/dev/null || true
            fi
            echo "[OK] Purged $removed_count SpireAdvisor file(s) in custom directory: $norm_target"
        fi
    fi
    msg uninstall_done
}

if [ "$UNINSTALL" -eq 1 ]; then
    do_uninstall
    exit 0
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/spire-advisor-XXXXXX")
CACHE_DIR="$WORK_DIR/cache"
if [ -n "${HOME:-}" ] && [ -d "$HOME" ]; then
    USER_CACHE_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}"
    USER_CACHE_DIR="$USER_CACHE_ROOT/spire-advisor"
    if [ ! -L "$USER_CACHE_ROOT" ] && [ ! -L "$USER_CACHE_DIR" ]; then
        # shellcheck disable=SC3067
        if (umask 077 && mkdir -p -- "$USER_CACHE_DIR") 2>/dev/null && [ -d "$USER_CACHE_DIR" ] && [ -O "$USER_CACHE_DIR" ]; then
            CACHE_DIR="$USER_CACHE_DIR"
        fi
    fi
fi
mkdir -p -- "$CACHE_DIR"
TARGET_MOD=""
SAVED_CFG=""
SAVED_MODELS=""
cleanup() {
    if [ -n "$TARGET_MOD" ]; then
        if [ -n "$SAVED_MODELS" ] && [ -d "$SAVED_MODELS" ]; then
            mkdir -p -- "$TARGET_MOD" 2>/dev/null || true
            if [ ! -e "$TARGET_MOD/models" ]; then
                mv -- "$SAVED_MODELS" "$TARGET_MOD/models" 2>/dev/null || true
            fi
        fi
        if [ -n "$SAVED_CFG" ] && [ -f "$SAVED_CFG" ]; then
            mkdir -p -- "$TARGET_MOD" 2>/dev/null || true
            if [ ! -e "$TARGET_MOD/SpireAdvisor.config.json" ]; then
                cp -p -- "$SAVED_CFG" "$TARGET_MOD/SpireAdvisor.config.json" 2>/dev/null || true
            fi
        fi
    fi
    rm -rf -- "$WORK_DIR"
}
trap cleanup EXIT

is_mainland_china_user() {
    loc="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
    case "$loc" in
        zh_CN*|zh-CN*|zh_SG*) return 0 ;;
    esac
    case "${TZ:-}" in
        *Asia/Shanghai*|*Asia/Chongqing*|*Asia/Harbin*|*Asia/Urumqi*|PRC) return 0 ;;
    esac
    return 1
}

BUILTIN_MIRRORS="https://gh-proxy.com/ https://v4.gh-proxy.org/ https://ghfast.top/ https://ghproxy.net/"
if is_mainland_china_user; then
    HF_WEIGHTS_MIRRORS="https://hf-mirror.com/Losmus/spirenet-sts2/resolve/main https://huggingface.co/Losmus/spirenet-sts2/resolve/main"
else
    HF_WEIGHTS_MIRRORS="https://huggingface.co/Losmus/spirenet-sts2/resolve/main https://hf-mirror.com/Losmus/spirenet-sts2/resolve/main"
fi
CHECKSUMS_RAW_URL="https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/checksums.json"
CHECKSUMS_SIG_RAW_URL="https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/checksums.json.sig"
MIN_MANIFEST_GENERATED_AT="2026-12-09T00:00:00Z"
# Set to public PEM from .github/scripts/keygen.py once CHECKSUMS_SIGNING_KEY is configured.
CHECKSUMS_PUBLIC_KEY_PEM="-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA4mRydknI8rZo2p8KcRqb
qtsINcBmwQn5NkgrBIzsAV5UbaSX0O8KWRDJch/EUoOsiJxqPLeOmGxqu0Q+7nrD
chXxKZEl28FFyJsrc11dEMJUAD76v4kWfalL3yXWtdjPHOusY2LsIfTShCLSrDpd
ZbOqyFAusEpFncfhBpuGPdun/+fCESX3w6Xw2lzFMWeMjmsfVJN4dtbeLgdeFa5X
xBQ4C3eqdPiyYltHdgvQjHccLckCcTSiK1LbF8BXJXgV5aRWYD9P+70kgOKJCfrT
XCHJd7K1t6pa/VZeG7amlrI6JIOaNhcJ42YDl4HZgMaDf3dL5tHPATEZrvwhwibK
HQIDAQAB
-----END PUBLIC KEY-----"

validate_safe_asset_name() {
    name="$1"
    if [ -z "$name" ] || [ "$name" = "." ] || [ "$name" = ".." ]; then
        echo "Error: unsafe asset filename rejected: '$name'" >&2
        exit 1
    fi
    if ! printf '%s' "$name" | grep -Eq '^[A-Za-z0-9._][A-Za-z0-9._-]*$'; then
        echo "Error: unsafe asset filename rejected: '$name'" >&2
        exit 1
    fi
}

validate_trusted_download_url() {
    url="$1"
    if ! printf '%s' "$url" | grep -Eq '^https://github\.com/(YuuLuo|Losmus)/'; then
        echo "Error: untrusted download URL rejected: '$url'" >&2
        exit 1
    fi
}

validate_mirror() {
    m_url="$1"
    [ -n "$m_url" ] || return 0
    if ! printf '%s' "$m_url" | grep -Eq '^https://[^[:space:]]+$'; then
        echo "Error: invalid --mirror URL (must start with https:// and contain no whitespace): '$m_url'" >&2
        exit 1
    fi
}

validate_tag() {
    t_val="$1"
    t_opt="$2"
    if [ -z "$t_val" ] || [ "$t_val" = "." ] || [ "$t_val" = ".." ] || ! printf '%s' "$t_val" | grep -Eq '^[A-Za-z0-9._][A-Za-z0-9._-]*$'; then
        echo "Error: invalid $t_opt value rejected: '$t_val'" >&2
        exit 1
    fi
}

validate_roles_list() {
    r_list="$1"
    OLD_IFS="$IFS"
    IFS=','
    for r_item in $r_list; do
        IFS="$OLD_IFS"
        r_clean=$(printf '%s' "$r_item" | tr '[:upper:]' '[:lower:]' | tr -d ' ')
        if [ -z "$r_clean" ] || ! printf '%s' "$r_clean" | grep -Eq '^[a-z0-9_-]+$'; then
            echo "Error: invalid role name rejected: '$r_item'" >&2
            exit 1
        fi
    done
    IFS="$OLD_IFS"
}

verify_checksums_sig() {
    json_file="$1"
    sig_file="$2"
    pub_pem_file="$3"
    [ -s "$json_file" ] && [ -s "$sig_file" ] && [ -s "$pub_pem_file" ] || return 1
    openssl dgst -sha256 -verify "$pub_pem_file" -signature "$sig_file" "$json_file" >/dev/null 2>&1
}

fetch_verified_manifest() {
    out_json="$1"
    [ -n "$CHECKSUMS_PUBLIC_KEY_PEM" ] || return 1
    if ! command -v openssl >/dev/null 2>&1; then
        echo "[WARN] openssl not found; skipping RSA signature verification for checksums.json." >&2
        return 1
    fi

    pub_pem="$WORK_DIR/checksums_pub.pem"
    printf '%s\n' "$CHECKSUMS_PUBLIC_KEY_PEM" > "$pub_pem"
    tmp_json="$WORK_DIR/manifest.json.tmp"
    tmp_sig="$WORK_DIR/manifest.sig.tmp"
    any_json=0
    max_json_bytes=1048576
    max_sig_bytes=4096

    if [ -n "$MIRROR" ]; then
        manifest_sources="$MIRROR DIRECT"
    else
        manifest_sources="DIRECT $BUILTIN_MIRRORS"
    fi

    for m in $manifest_sources; do
        if [ "$m" = "DIRECT" ]; then
            j_url="$CHECKSUMS_RAW_URL"
            s_url="$CHECKSUMS_SIG_RAW_URL"
        else
            j_url="${m%/}/$CHECKSUMS_RAW_URL"
            s_url="${m%/}/$CHECKSUMS_SIG_RAW_URL"
        fi
        rm -f -- "$tmp_json" "$tmp_sig"
        if curl -fsSL --proto '=https' --connect-timeout 8 --max-time 15 --max-filesize "$max_json_bytes" -o "$tmp_json" -- "$j_url" 2>/dev/null && [ -s "$tmp_json" ]; then
            j_size=$(wc -c < "$tmp_json" | tr -d '[:space:]')
            if [ -z "$j_size" ] || [ "$j_size" -gt "$max_json_bytes" ]; then
                rm -f -- "$tmp_json"
                continue
            fi
            any_json=1
            if curl -fsSL --proto '=https' --connect-timeout 8 --max-time 15 --max-filesize "$max_sig_bytes" -o "$tmp_sig" -- "$s_url" 2>/dev/null && [ -s "$tmp_sig" ]; then
                s_size=$(wc -c < "$tmp_sig" | tr -d '[:space:]')
                if [ -z "$s_size" ] || [ "$s_size" -gt "$max_sig_bytes" ]; then
                    rm -f -- "$tmp_sig"
                    continue
                fi
                if verify_checksums_sig "$tmp_json" "$tmp_sig" "$pub_pem"; then
                    gen_at=$(awk '/^  "generated_at": "/ { s=$0; sub(/^[^"]*"[^"]*"[^"]*"/, "", s); sub(/".*/, "", s); print s; exit }' "$tmp_json")
                    if [ -n "$gen_at" ] && [ "$(printf '%s\n%s\n' "$gen_at" "$MIN_MANIFEST_GENERATED_AT" | LC_ALL=C sort | head -n1)" = "$gen_at" ] && [ "$gen_at" != "$MIN_MANIFEST_GENERATED_AT" ]; then
                        echo "[WARN] Stale checksums manifest (generated_at=$gen_at < $MIN_MANIFEST_GENERATED_AT) from $j_url; trying next source." >&2
                        continue
                    fi
                    mv -f -- "$tmp_json" "$out_json"
                    rm -f -- "$tmp_sig"
                    return 0
                fi
                echo "[WARN] Checksums signature verification failed from $j_url; trying next source." >&2
            fi
        fi
    done

    rm -f -- "$tmp_json" "$tmp_sig"
    if [ "$any_json" -eq 1 ]; then
        echo "SECURITY ERROR: checksums.json was fetched but signature verification failed across all sources." >&2
        exit 1
    fi
    return 1
}

manifest_extract_release_json() {
    manifest_file="$1"
    target_repo="$2"
    target_tag="$3"
    out_file="$4"
    [ -s "$manifest_file" ] || return 1

    resolved_tag="$target_tag"
    if [ -z "$resolved_tag" ] || [ "$resolved_tag" = "latest" ]; then
        resolved_tag=$(awk -v repo="$target_repo" '
            function k(l, s) { s=l; sub(/^[^"]*"/, "", s); sub(/".*/, "", s); return s }
            function v(l, s) { s=l; sub(/^[^"]*"[^"]*"[^"]*"/, "", s); sub(/".*/, "", s); return s }
            /^    "[^"]+": \{/ { cur_repo = k($0); next }
            cur_repo == repo && /^      "latest": "/ { print v($0); exit }
        ' "$manifest_file")
    fi
    [ -n "$resolved_tag" ] || return 1

    rows=$(awk -v repo="$target_repo" -v tag="$resolved_tag" '
        function k(l, s) { s=l; sub(/^[^"]*"/, "", s); sub(/".*/, "", s); return s }
        function v(l, s) { s=l; sub(/^[^"]*"[^"]*"[^"]*"/, "", s); sub(/".*/, "", s); return s }
        /^    "[^"]+": \{/ { cur_repo = k($0); cur_tag = ""; cur_asset = ""; next }
        cur_repo == repo && /^        "[^"]+": \{/ { cur_tag = k($0); cur_asset = ""; next }
        cur_repo == repo && cur_tag == tag && /^            "[^"]+": \{/ {
            cur_asset = k($0); sha = ""; url = ""; next
        }
        cur_repo == repo && cur_tag == tag && cur_asset != "" && /^              "sha256": "/ {
            sha = tolower(v($0)); next
        }
        cur_repo == repo && cur_tag == tag && cur_asset != "" && /^              "url": "/ {
            url = v($0); next
        }
        cur_repo == repo && cur_tag == tag && cur_asset != "" && /^            \}/ {
            if (sha != "" && url != "") {
                printf "%s\t%s\t%s\n", cur_asset, sha, url
            }
            cur_asset = ""
        }
    ' "$manifest_file")

    [ -n "$rows" ] || return 1

    rows_file="${out_file}.rows"
    printf '%s\n' "$rows" > "$rows_file"
    : > "$out_file"
    printf '{\n  "tag_name": "%s",\n  "assets": [\n' "$resolved_tag" >> "$out_file"
    while IFS='	' read -r a_name a_sha a_url; do
        [ -n "$a_name" ] || continue
        if ! validate_safe_asset_name "$a_name"; then
            rm -f -- "$rows_file" "$out_file"
            exit 1
        fi
        if ! validate_trusted_download_url "$a_url"; then
            rm -f -- "$rows_file" "$out_file"
            exit 1
        fi
        if ! printf '%s' "$a_sha" | grep -Eq '^[0-9a-fA-F]{64}$'; then
            rm -f -- "$rows_file" "$out_file"
            echo "Error: invalid SHA-256 in signed manifest for $target_repo ($resolved_tag) asset $a_name" >&2
            exit 1
        fi
        printf '    {"name": "%s", "browser_download_url": "%s"},\n' "$a_name" "$a_url" >> "$out_file"
        printf '    "%s  %s"\n' "$a_sha" "$a_name" >> "$out_file"
    done < "$rows_file"
    rm -f -- "$rows_file"
    printf '  ]\n}\n' >> "$out_file"
    return 0
}

find_sha256_in_release_json() {
    json_file="$1"
    target_name="$2"
    [ -s "$json_file" ] && [ -n "$target_name" ] || return 0
    awk -v fname="$target_name" '
        {
            gsub(/\\r\\n|\\n|\\r/, "\n")
            n = split($0, lines, "\n")
            for (i = 1; i <= n; i++) {
                line = lines[i]
                pos = index(line, fname)
                if (pos > 0) {
                    before = (pos > 1) ? substr(line, pos - 1, 1) : ""
                    after_pos = pos + length(fname)
                    after = (after_pos <= length(line)) ? substr(line, after_pos, 1) : ""
                    ok_before = (before == "" || before ~ /[ \t`|*]/)
                    ok_after = (after == "" || after ~ /[ \t`|"]/)
                    if (ok_before && ok_after && match(line, /[0-9a-fA-F]{64}/)) {
                        print tolower(substr(line, RSTART, RLENGTH))
                        exit
                    }
                }
            }
        }
    ' "$json_file"
}

fetch_json() {
    url="$1"
    out="$2"
    if curl -fsSL --proto '=https' --connect-timeout 8 --max-time 15 -H "User-Agent: spire-advisor-installer" -H "Accept: application/vnd.github+json" -o "$out" -- "$url" 2>/dev/null; then
        return
    fi
    echo "Error: failed to fetch release metadata directly from $url" >&2
    exit 1
}

try_single_download() {
    final_url="$1"
    dest="$2"
    if ! printf '%s' "$final_url" | grep -Eq '^https://[^[:space:]]+$'; then
        echo "[WARN] Refusing non-HTTPS download URL: $final_url" >&2
        return 1
    fi
    if curl -fL -C - --proto '=https' --connect-timeout 15 --retry 2 --retry-delay 2 -o "$dest" -- "$final_url"; then
        return 0
    fi
    rm -f -- "$dest"
    curl -fL --proto '=https' --connect-timeout 15 --retry 2 --retry-delay 2 -o "$dest" -- "$final_url"
}

download_with_verify() {
    url="$1"
    dest="$2"
    expected_sha="$3"
    preferred_urls="${4:-}"
    validate_trusted_download_url "$url"
    if [ -z "$expected_sha" ] || ! printf '%s' "$expected_sha" | grep -Eq '^[0-9a-fA-F]{64}$'; then
        echo "Error: refusing to download $(basename "$dest"): missing or invalid expected SHA-256." >&2
        exit 1
    fi
    expected_sha=$(printf '%s' "$expected_sha" | tr '[:upper:]' '[:lower:]')
    if [ "$FORCE" -eq 0 ] && [ -f "$dest" ]; then
        actual=$(sha256_file "$dest")
        if [ "$actual" = "$expected_sha" ]; then
            echo "[OK] Cached file verified: $(basename "$dest")"
            return
        fi
    fi
    if [ "$FORCE" -eq 1 ]; then
        rm -f -- "$dest"
    fi

    if [ -n "$MIRROR" ]; then
        try_single_download "${MIRROR%/}/$url" "$dest"
        actual=$(sha256_file "$dest")
        [ "$actual" = "$expected_sha" ] || { rm -f -- "$dest"; echo "Error: SHA-256 mismatch" >&2; exit 1; }
        echo "[OK] SHA-256 verified: $actual"
        return
    fi

    for pu in $preferred_urls; do
        if try_single_download "$pu" "$dest"; then
            actual=$(sha256_file "$dest")
            if [ "$actual" = "$expected_sha" ]; then
                echo "[OK] SHA-256 verified: $actual"
                return
            fi
            echo "[WARN] SHA-256 mismatch from $pu; discarding."
            rm -f -- "$dest"
        fi
    done

    for m in "DIRECT" $BUILTIN_MIRRORS; do
        if [ "$m" = "DIRECT" ]; then
            final_url="$url"
        else
            echo "[WARN] Trying built-in mirror $m ..."
            final_url="${m%/}/$url"
        fi
        if try_single_download "$final_url" "$dest"; then
            actual=$(sha256_file "$dest")
            if [ "$actual" = "$expected_sha" ]; then
                echo "[OK] SHA-256 verified: $actual"
                return
            fi
            echo "[WARN] SHA-256 mismatch from $final_url; discarding."
            rm -f -- "$dest"
        fi
    done
    echo "Error: failed to download $(basename "$dest") from direct and all built-in mirrors." >&2
    exit 1
}

check_game_version() {
    expected="$1"
    if [ "$SKIP_VERSION_CHECK" -eq 1 ]; then
        echo "[WARN] Skipping game version check."
        return
    fi
    if [ -z "$expected" ]; then
        msg version_unknown_skip
        return
    fi
    if [ ! -f "$RELEASE_INFO" ]; then
        echo "Error: missing $RELEASE_INFO" >&2
        exit 1
    fi
    if ! grep -Eq "\"version\"[[:space:]]*:[[:space:]]*\"$expected\"" "$RELEASE_INFO"; then
        actual_ver=$(grep -Eo '"version"[[:space:]]*:[[:space:]]*"[^"]*"' "$RELEASE_INFO" | head -n1 | sed 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
        [ -n "$actual_ver" ] || actual_ver="unknown"
        if [ "$YES" -eq 1 ]; then
            echo "Error: game version mismatch in $RELEASE_INFO (found $actual_ver, expected $expected). Please check the original author's update announcements (or use --skipversioncheck to force)." >&2
            exit 1
        fi
        printf '\n'
        msg version_mismatch_title "$actual_ver" "$expected"
        msg version_mismatch_opt_cancel
        msg version_mismatch_opt_anyway
        msg version_mismatch_prompt
        if ! read_prompt; then
            msg version_mismatch_cancelled
            exit 0
        fi
        first_choice=$(printf '%s' "$READ_INPUT" | tr -d '[:space:]')
        if [ "$first_choice" != "2" ]; then
            msg version_mismatch_cancelled
            exit 0
        fi
        printf '\n'
        msg version_mismatch_risk "$actual_ver" "$expected"
        msg version_mismatch_opt_cancel
        msg version_mismatch_opt_confirm
        msg version_mismatch_confirm_prompt
        if ! read_prompt; then
            msg version_mismatch_cancelled
            exit 0
        fi
        second_choice=$(printf '%s' "$READ_INPUT" | tr -d '[:space:]')
        if [ "$second_choice" != "2" ]; then
            msg version_mismatch_cancelled
            exit 0
        fi
        msg version_mismatch_confirmed "$actual_ver" "$expected"
        return
    fi
    echo "[OK] Game version verified: $expected"
}

check_mod_up_to_date() {
    expected_ver="$1"
    target_mod="$MODS_DIR/SpireAdvisor"
    for rel in "SpireAdvisor.dll" "SpireAdvisor.json" "server/advisor_server.py" "vocab/vocab.json"; do
        [ -f "$target_mod/$rel" ] || return 1
    done
    [ -n "$expected_ver" ] || return 0
    local_ver=$(grep -Eo '"version"[[:space:]]*:[[:space:]]*"[^"]+"' "$target_mod/SpireAdvisor.json" | head -n1 | sed 's/.*"version"[[:space:]]*:[[:space:]]*"v\{0,1\}\([^"]*\)".*/\1/')
    [ "$local_ver" = "${expected_ver#v}" ]
}

check_weights_up_to_date() {
    net_json="$1"
    [ "$ROLES" = "none" ] && return 0
    [ -d "$MODELS_DIR" ] || return 1
    # Extract "<64-hex> <file>.pt" pairs from release body (handles both manifest and single-line GitHub API JSON)
    pt_list="$WORK_DIR/pt_checksums.txt"
    awk '
        {
            gsub(/\\r\\n|\\n|\\r/, "\n")
            n = split($0, lines, "\n")
            for (i = 1; i <= n; i++) {
                line = lines[i]
                if (match(line, /[0-9a-fA-F]{64}[ \t]+[A-Za-z0-9._][A-Za-z0-9._-]*\.pt/)) {
                    seg = substr(line, RSTART, RLENGTH)
                    split(seg, parts, /[ \t]+/)
                    print tolower(parts[1]), parts[2]
                }
            }
        }
    ' "$net_json" > "$pt_list" || true
    if [ ! -s "$pt_list" ]; then
        has_pt_asset=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*\.pt"' "$net_json" | head -n1 || true)
        has_pack_asset=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*STS2-[^"]*\.zip"' "$net_json" | head -n1 || true)
        if [ -z "$has_pt_asset" ] && [ -n "$has_pack_asset" ]; then
            for _pt in "$MODELS_DIR"/*.pt; do
                [ -f "$_pt" ] && return 0
            done
        fi
        return 1
    fi

    if [ "$ROLES" = "all" ]; then
        while read -r sha fname; do
            [ -f "$MODELS_DIR/$fname" ] || return 1
            actual=$(sha256_file "$MODELS_DIR/$fname")
            [ "$actual" = "$sha" ] || return 1
        done < "$pt_list"
        return 0
    else
        OLD_IFS="$IFS"
        IFS=','
        for role in $ROLES; do
            IFS="$OLD_IFS"
            PREFIX=$(printf '%s' "$role" | tr '[:lower:]' '[:upper:]' | tr -d ' ')
            line=$(grep -Ei " ${PREFIX}-" "$pt_list" | head -n1 || true)
            [ -n "$line" ] || { IFS="$OLD_IFS"; return 1; }
            sha=$(printf '%s' "$line" | awk '{print $1}')
            fname=$(printf '%s' "$line" | awk '{print $2}')
            [ -f "$MODELS_DIR/$fname" ] || { IFS="$OLD_IFS"; return 1; }
            actual=$(sha256_file "$MODELS_DIR/$fname")
            [ "$actual" = "$sha" ] || { IFS="$OLD_IFS"; return 1; }
        done
        IFS="$OLD_IFS"
        return 0
    fi
}

validate_mirror "$MIRROR"
validate_tag "$ADVISOR_TAG" "--advisortag"
validate_tag "$WEIGHTS_TAG" "--weightstag"
validate_roles_list "$ROLES"

# Resolve SpireAdvisor release info
ADVISOR_ZIP="$LOCAL_ADVISOR_ZIP"
EXPECTED_VER=""
TARGET_MOD_VER=""
ADV_URL=""
ADV_NAME=""
ADV_SHA=""

resolve_local_scan_dir() {
    if is_piped_script; then
        return 0
    fi
    [ -f "$0" ] || return 0
    s_dir=$(dirname -- "$0")
    CDPATH='' cd -P -- "$s_dir" 2>/dev/null && pwd -P || return 0
}

zip_artifact_kind() {
    z_path="$1"
    [ -f "$z_path" ] || { printf 'other'; return; }
    entries=""
    if command -v unzip >/dev/null 2>&1; then
        entries=$(unzip -Z -1 -- "$z_path" 2>/dev/null) || { printf 'other'; return; }
    elif command -v python3 >/dev/null 2>&1; then
        entries=$(python3 - "$z_path" <<'PY' 2>/dev/null
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "r") as zf:
    for info in zf.infolist():
        print(info.filename)
PY
        ) || { printf 'other'; return; }
    else
        printf 'other'
        return
    fi
    printf '%s\n' "$entries" | awk '
        BEGIN { has_pt = 0 }
        {
            s = $0
            gsub(/\\/, "/", s)
            n = split(s, parts, "/")
            leaf = tolower(parts[n])
            if (leaf == "spireadvisor.dll") { print "mod"; found = 1; exit }
            if (leaf ~ /\.pt$/) { has_pt = 1 }
        }
        END {
            if (!found) {
                if (has_pt) print "weights"; else print "other"
            }
        }
    '
}

select_local_artifacts_interactive() {
    scan_dir="$1"
    need_mod="$2"
    need_weights="$3"
    FOUND_MOD_ZIP=""
    FOUND_MOD_LABEL=""
    FOUND_WEIGHTS_PATH=""
    FOUND_WEIGHTS_LABEL=""

    [ -n "$scan_dir" ] && [ -d "$scan_dir" ] || return 1

    pt_count=0
    pt_summary=""
    first_weights_zip=""
    first_weights_zip_name=""

    # Iterate top-level files sorted newest first (handles spaces in filenames)
    OLD_IFS="$IFS"
    IFS='
'
    for f in $(ls -1t -- "$scan_dir" 2>/dev/null || true); do
        IFS="$OLD_IFS"
        full="$scan_dir/$f"
        [ -f "$full" ] || continue
        low=$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')
        case "$low" in
            *.zip)
                kind=$(zip_artifact_kind "$full")
                if [ "$need_mod" -eq 1 ] && [ "$kind" = "mod" ] && [ -z "$FOUND_MOD_ZIP" ]; then
                    FOUND_MOD_ZIP="$full"
                    FOUND_MOD_LABEL="$f"
                elif [ "$need_weights" -eq 1 ] && [ "$kind" = "weights" ] && [ -z "$first_weights_zip" ]; then
                    first_weights_zip="$full"
                    first_weights_zip_name="$f"
                fi
                ;;
            *.pt)
                if [ "$need_weights" -eq 1 ]; then
                    pt_count=$((pt_count + 1))
                    if [ "$pt_count" -le 3 ]; then
                        if [ -z "$pt_summary" ]; then pt_summary="$f"; else pt_summary="$pt_summary, $f"; fi
                    elif [ "$pt_count" -eq 4 ]; then
                        pt_summary="$pt_summary, ..."
                    fi
                fi
                ;;
        esac
    done
    IFS="$OLD_IFS"

    if [ "$need_weights" -eq 1 ]; then
        if [ "$pt_count" -gt 0 ]; then
            FOUND_WEIGHTS_PATH="$scan_dir"
            FOUND_WEIGHTS_LABEL=$(msg local_found_pt_label "$pt_count" "$pt_summary")
        elif [ -n "$first_weights_zip" ]; then
            FOUND_WEIGHTS_PATH="$first_weights_zip"
            FOUND_WEIGHTS_LABEL="$first_weights_zip_name"
        fi
    fi

    if [ -z "$FOUND_MOD_ZIP" ] && [ -z "$FOUND_WEIGHTS_PATH" ]; then
        return 1
    fi

    msg local_found_title "$scan_dir"
    [ -n "$FOUND_MOD_ZIP" ] && printf '    Mod     : %s\n' "$FOUND_MOD_LABEL"
    [ -n "$FOUND_WEIGHTS_PATH" ] && printf '    Weights : %s\n' "$FOUND_WEIGHTS_LABEL"
    msg local_found_warn
    msg local_found_opt_use
    msg local_found_opt_remote
    msg local_found_prompt
    if ! read_prompt; then
        CHOICE="1"
    else
        CHOICE=$(printf '%s' "$READ_INPUT" | tr -d '[:space:]')
    fi
    if [ -z "$CHOICE" ] || [ "$CHOICE" = "1" ]; then
        msg local_found_using
        return 0
    fi
    msg local_found_remote
    return 1
}

MANIFEST_JSON="$WORK_DIR/checksums.json"
HAS_MANIFEST=0
NEED_LOCAL_MOD_SCAN=0
NEED_LOCAL_WEIGHTS_SCAN=0
if [ "$YES" -eq 0 ] && [ -z "$ADVISOR_ZIP" ]; then NEED_LOCAL_MOD_SCAN=1; fi
if [ "$YES" -eq 0 ] && [ "$ROLES" != "none" ] && [ -z "$LOCAL_WEIGHTS_PATH" ]; then NEED_LOCAL_WEIGHTS_SCAN=1; fi
if [ "$NEED_LOCAL_MOD_SCAN" -eq 1 ] || [ "$NEED_LOCAL_WEIGHTS_SCAN" -eq 1 ]; then
    SCAN_DIR=$(resolve_local_scan_dir)
    if [ -n "$SCAN_DIR" ] && select_local_artifacts_interactive "$SCAN_DIR" "$NEED_LOCAL_MOD_SCAN" "$NEED_LOCAL_WEIGHTS_SCAN"; then
        [ -n "$FOUND_MOD_ZIP" ] && ADVISOR_ZIP="$FOUND_MOD_ZIP"
        [ -n "$FOUND_WEIGHTS_PATH" ] && LOCAL_WEIGHTS_PATH="$FOUND_WEIGHTS_PATH"
    fi
fi
if [ -z "$ADVISOR_ZIP" ] || { [ "$ROLES" != "none" ] && [ -z "$LOCAL_WEIGHTS_PATH" ]; }; then
    if fetch_verified_manifest "$MANIFEST_JSON"; then
        HAS_MANIFEST=1
    fi
fi

if [ -z "$ADVISOR_ZIP" ]; then
    ADV_JSON="$WORK_DIR/adv.json"
    if [ "$HAS_MANIFEST" -eq 0 ] || ! manifest_extract_release_json "$MANIFEST_JSON" "YuuLuo/spire-advisor" "$ADVISOR_TAG" "$ADV_JSON"; then
        echo "[WARN] Signed checksums manifest unavailable for YuuLuo/spire-advisor ($ADVISOR_TAG); falling back to direct api.github.com." >&2
        if [ "$ADVISOR_TAG" = "latest" ]; then
            API_URL="https://api.github.com/repos/YuuLuo/spire-advisor/releases/latest"
        else
            API_URL="https://api.github.com/repos/YuuLuo/spire-advisor/releases/tags/$ADVISOR_TAG"
        fi
        fetch_json "$API_URL" "$ADV_JSON"
    fi
    ADV_URL=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*SpireAdvisor-v[^"]*-STS2-[^"]*\.zip"' "$ADV_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
    if [ -z "$ADV_URL" ]; then
        echo "Error: could not find SpireAdvisor release zip." >&2
        exit 1
    fi
    validate_trusted_download_url "$ADV_URL"
    ADV_NAME=$(basename -- "$ADV_URL")
    validate_safe_asset_name "$ADV_NAME"
    TARGET_MOD_VER=$(printf '%s' "$ADV_NAME" | sed -n 's/SpireAdvisor-v\([^-]*\)-STS2-.*/\1/p')
    EXPECTED_VER=$(printf '%s' "$ADV_NAME" | sed -n 's/.*STS2-\(v[0-9.]*\)\.zip/\1/p')
    ADV_SHA=$(find_sha256_in_release_json "$ADV_JSON" "$ADV_NAME")
    ADVISOR_ZIP="$CACHE_DIR/$ADV_NAME"
else
    msg offline_advisor_warn "$ADVISOR_ZIP"
    TARGET_MOD_VER=$(basename -- "$ADVISOR_ZIP" | sed -n 's/SpireAdvisor-v\([^-]*\)-STS2-.*/\1/p')
    VER_MATCH=$(basename "$ADVISOR_ZIP" | sed -n 's/.*STS2-\(v[0-9.]*\)\.zip/\1/p')
    [ -n "$VER_MATCH" ] && EXPECTED_VER="$VER_MATCH"
fi

check_game_version "$EXPECTED_VER"

if [ "$MODELS_DIR_EXPLICIT" -eq 0 ] && [ "$YES" -eq 0 ] && [ "$ROLES" != "none" ]; then
    MOD_LOCAL_MODELS="$MODS_DIR/SpireAdvisor/models"
    select_models_dir_interactive "$DEFAULT_MODELS_DIR" "$MOD_LOCAL_MODELS" models_dir_title
    MODELS_DIR="$SELECTED_MODELS_DIR"
    DEST_PTS=$(count_pt_files "$MODELS_DIR")
    if [ "$DEST_PTS" -eq 0 ]; then
        for kd in "$DEFAULT_MODELS_DIR" "$MOD_LOCAL_MODELS"; do
            if [ "${kd%/}" != "${MODELS_DIR%/}" ]; then
                EXISTING_PTS=$(count_pt_files "$kd")
                if [ "$EXISTING_PTS" -gt 0 ]; then
                    msg found_existing_models "$kd" "$EXISTING_PTS" "$MODELS_DIR"
                    if ! read_prompt; then
                        ANS="y"
                    else
                        ANS="$READ_INPUT"
                    fi
                    ANS=$(printf '%s' "$ANS" | tr '[:upper:]' '[:lower:]' | tr -d ' ')
                    if [ -z "$ANS" ] || [ "$ANS" = "y" ] || [ "$ANS" = "yes" ]; then
                        move_models_dir "$kd" "$MODELS_DIR"
                    fi
                    break
                fi
            fi
        done
    fi
fi

NET_JSON="$WORK_DIR/net.json"
if [ "$ROLES" != "none" ] && [ -z "$LOCAL_WEIGHTS_PATH" ]; then
    if [ "$HAS_MANIFEST" -eq 0 ] || ! manifest_extract_release_json "$MANIFEST_JSON" "YuuLuo/spirenet" "$WEIGHTS_TAG" "$NET_JSON"; then
        echo "[WARN] Signed checksums manifest unavailable for YuuLuo/spirenet ($WEIGHTS_TAG); falling back to direct api.github.com." >&2
        if [ "$WEIGHTS_TAG" = "latest" ]; then
            NET_API="https://api.github.com/repos/YuuLuo/spirenet/releases/latest"
        else
            NET_API="https://api.github.com/repos/YuuLuo/spirenet/releases/tags/$WEIGHTS_TAG"
        fi
        fetch_json "$NET_API" "$NET_JSON"
    fi
fi

MOD_OK=0
if check_mod_up_to_date "$TARGET_MOD_VER"; then MOD_OK=1; fi

WEIGHTS_OK=0
if [ "$ROLES" = "none" ]; then
    WEIGHTS_OK=1
elif [ -z "$LOCAL_WEIGHTS_PATH" ] && check_weights_up_to_date "$NET_JSON"; then
    WEIGHTS_OK=1
fi

confirm_purge_data_interactive() {
    [ "$PURGE_DATA" -eq 1 ] && return
    [ "$YES" -eq 1 ] && return
    if [ "$UI_LANG" = "zh" ]; then
        printf '是否同时清理已下载的模型权重和配置文件？ [y/N]: '
    else
        printf 'Also remove downloaded model weights and config? [y/N]: '
    fi
    if read_prompt; then
        case "$READ_INPUT" in
            y|Y|yes|YES|Yes) PURGE_DATA=1 ;;
        esac
    fi
}

if [ "$FORCE" -eq 0 ] && [ "$MOD_OK" -eq 1 ] && [ "$WEIGHTS_OK" -eq 1 ]; then
    if [ "$YES" -eq 1 ]; then
        msg mod_up_to_date "v$TARGET_MOD_VER"
        exit 0
    fi
    echo ""
    msg already_installed "v$TARGET_MOD_VER"
    msg menu_1
    msg menu_2
    msg menu_3
    msg menu_4
    msg menu_5
    msg menu_prompt
    if ! read_prompt; then
        CHOICE="1"
    else
        CHOICE="$READ_INPUT"
    fi
    [ -n "$CHOICE" ] || CHOICE="1"
    case "$CHOICE" in
        1) msg menu_keep; exit 0 ;;
        2) FORCE=1 ;;
        3)
            select_models_dir_interactive "$DEFAULT_MODELS_DIR" "$MODS_DIR/SpireAdvisor/models" move_target_title
            move_models_dir "$MODELS_DIR" "$SELECTED_MODELS_DIR"
            exit 0
            ;;
        4) uninstall_models_only "$MODELS_DIR"; exit 0 ;;
        5) confirm_purge_data_interactive; do_uninstall; exit 0 ;;
        *) msg menu_invalid; exit 0 ;;
    esac
fi

if [ "$FORCE" -eq 0 ] && [ "$YES" -eq 0 ] && [ -d "$MODS_DIR/SpireAdvisor" ] && { [ "$MOD_OK" -eq 0 ] || [ "$WEIGHTS_OK" -eq 0 ]; }; then
    echo ""
    if [ "$UI_LANG" = "zh" ]; then
        echo "检测到本地 SpireAdvisor 安装不完整或版本过旧："
        echo "  [1] 修复 / 升级到最新版本（推荐，直接回车）"
        echo "  [2] 卸载 SpireAdvisor"
        echo "  [3] 取消并退出"
        printf '请选择 [1-3, 默认 1]: '
    else
        echo "Detected an incomplete or outdated SpireAdvisor installation:"
        echo "  [1] Repair / upgrade to latest (recommended, press Enter)"
        echo "  [2] Uninstall SpireAdvisor"
        echo "  [3] Cancel and exit"
        printf 'Choose an option [1-3, default 1]: '
    fi
    if ! read_prompt; then
        P_CHOICE="1"
    else
        P_CHOICE="$READ_INPUT"
    fi
    [ -n "$P_CHOICE" ] || P_CHOICE="1"
    case "$P_CHOICE" in
        1) ;;
        2) confirm_purge_data_interactive; do_uninstall; exit 0 ;;
        3) msg menu_keep; exit 0 ;;
        *) msg menu_invalid; exit 0 ;;
    esac
fi

if [ "$FORCE" -eq 1 ] || [ "$MOD_OK" -eq 0 ]; then
    if [ -d "$MODS_DIR/SpireAdvisor" ]; then
        assert_dir_writable "$MODS_DIR/SpireAdvisor" hint_gamedir_perm
    else
        assert_dir_writable "$MODS_DIR" hint_gamedir_perm
    fi
fi
if [ "$ROLES" != "none" ] && { [ "$FORCE" -eq 1 ] || [ "$WEIGHTS_OK" -eq 0 ]; }; then
    assert_dir_writable "$MODELS_DIR" hint_modelsdir_perm
fi

extract_zip() {
    zip_file="$1"
    dest_dir="$2"
    use_python=0
    if command -v unzip >/dev/null 2>&1; then
        bad_entry=$(unzip -Z -1 -- "$zip_file" | LC_ALL=C awk '
            {
                orig = $0
                norm = $0
                gsub(/\\/, "/", norm)
                if (norm ~ /^\/|^[A-Za-z]:|(^|\/)\.\.(\/|$)/) { print orig; exit }
            }
        ')
        if [ -n "$bad_entry" ]; then
            echo "Error: unsafe zip entry path rejected (possible Zip Slip): '$bad_entry'" >&2
            exit 1
        fi
        bad_link=$(unzip -Z -- "$zip_file" | LC_ALL=C awk '/^l/ { print; exit }')
        if [ -n "$bad_link" ]; then
            echo "Error: unsafe symlink entry in zip rejected: '$bad_link'" >&2
            exit 1
        fi
        has_backslash=$(unzip -Z -1 -- "$zip_file" | LC_ALL=C awk '/\\/ { print "1"; exit }')
        if [ -z "$has_backslash" ]; then
            unzip -q -- "$zip_file" -d "$dest_dir"
            return
        fi
        use_python=1
    else
        use_python=1
    fi

    if [ "$use_python" -eq 1 ] && command -v python3 >/dev/null 2>&1; then
        python3 - "$zip_file" "$dest_dir" <<'PY'
import os, sys, zipfile
zip_path, dest_dir = sys.argv[1], os.path.realpath(sys.argv[2])
os.makedirs(dest_dir, exist_ok=True)
with zipfile.ZipFile(zip_path, "r") as zf:
    for info in zf.infolist():
        name = info.filename
        norm = name.replace("\\", "/")
        if norm.startswith("/") or (len(norm) >= 2 and norm[1] == ":") or ".." in norm.split("/"):
            sys.stderr.write(f"Error: unsafe zip entry path rejected: {name}\n")
            sys.exit(1)
        if ((info.external_attr >> 16) & 0o170000) == 0o120000:
            sys.stderr.write(f"Error: unsafe symlink entry in zip rejected: {name}\n")
            sys.exit(1)
        target = os.path.realpath(os.path.join(dest_dir, norm))
        if target != dest_dir and not target.startswith(dest_dir + os.sep):
            sys.stderr.write(f"Error: zip entry escapes destination: {name}\n")
            sys.exit(1)
        if norm.endswith("/"):
            os.makedirs(target, exist_ok=True)
        else:
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with zf.open(info, "r") as src, open(target, "wb") as dst:
                dst.write(src.read())
PY
    else
        echo "Error: python3 is required to safely extract Windows-formatted zip archive $zip_file." >&2
        exit 1
    fi
}

# 1. Install or skip mod
if [ "$FORCE" -eq 0 ] && [ "$MOD_OK" -eq 1 ]; then
    msg skip_mod "v$TARGET_MOD_VER"
else
    if [ -d "$MODS_DIR/SpireAdvisor" ] && [ "$FORCE" -eq 0 ]; then
        msg repairing_mod
    fi
    if [ -z "$LOCAL_ADVISOR_ZIP" ]; then
        download_with_verify "$ADV_URL" "$ADVISOR_ZIP" "$ADV_SHA"
    fi

    ADV_EXTRACT="$WORK_DIR/adv_extract"
    mkdir -p -- "$ADV_EXTRACT"
    extract_zip "$ADVISOR_ZIP" "$ADV_EXTRACT"
    DLL_PATH=$(find "$ADV_EXTRACT" -name "SpireAdvisor.dll" | head -n1)
    if [ -z "$DLL_PATH" ]; then
        echo "Error: SpireAdvisor.dll not found in $ADVISOR_ZIP" >&2
        exit 1
    fi
    SRC_MOD=$(dirname "$DLL_PATH")
    TARGET_MOD="$MODS_DIR/SpireAdvisor"
    mkdir -p -- "$MODS_DIR"

    SAVED_CFG=""
    SAVED_MODELS=""
    if [ -f "$TARGET_MOD/SpireAdvisor.config.json" ]; then
        SAVED_CFG="$WORK_DIR/SpireAdvisor.config.json"
        cp -p -- "$TARGET_MOD/SpireAdvisor.config.json" "$SAVED_CFG"
    fi
    if [ -d "$TARGET_MOD/models" ]; then
        SAVED_MODELS="$WORK_DIR/saved_models"
        mv -- "$TARGET_MOD/models" "$SAVED_MODELS"
    fi

    rm -rf -- "$TARGET_MOD"
    mkdir -p -- "$TARGET_MOD"
    cp -R -- "$SRC_MOD/." "$TARGET_MOD/"

    if [ -n "$SAVED_CFG" ] && [ -f "$SAVED_CFG" ]; then
        cp -p -- "$SAVED_CFG" "$TARGET_MOD/SpireAdvisor.config.json"
        SAVED_CFG=""
    fi
    if [ -n "$SAVED_MODELS" ] && [ -d "$SAVED_MODELS" ]; then
        rm -rf -- "$TARGET_MOD/models"
        mv -- "$SAVED_MODELS" "$TARGET_MOD/models"
        SAVED_MODELS=""
    fi
    echo "[OK] Installed SpireAdvisor into $TARGET_MOD"
fi

# 2. Weights
if [ "$ROLES" != "none" ]; then
    if [ "$FORCE" -eq 0 ] && [ "$WEIGHTS_OK" -eq 1 ]; then
        msg skip_weights
    else
        mkdir -p -- "$MODELS_DIR"
        if [ -n "$LOCAL_WEIGHTS_PATH" ]; then
            msg offline_weights_warn "$LOCAL_WEIGHTS_PATH"
            if [ -d "$LOCAL_WEIGHTS_PATH" ]; then
                find "$LOCAL_WEIGHTS_PATH" -maxdepth 1 -name "*.pt" -exec cp -f -- {} "$MODELS_DIR/" \;
            elif [ "${LOCAL_WEIGHTS_PATH%.zip}" != "$LOCAL_WEIGHTS_PATH" ]; then
                W_EXT="$WORK_DIR/w_extract"
                mkdir -p -- "$W_EXT"
                extract_zip "$LOCAL_WEIGHTS_PATH" "$W_EXT"
                find "$W_EXT" -name "*.pt" -exec cp -f -- {} "$MODELS_DIR/" \;
            else
                cp -f -- "$LOCAL_WEIGHTS_PATH" "$MODELS_DIR/"
            fi
        else
            if [ "$ROLES" = "all" ]; then
                HAS_PT=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*\.pt"' "$NET_JSON" | head -n1 || true)
                PACK_URL=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*STS2-[^"]*\.zip"' "$NET_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' || true)
                if [ -n "$PACK_URL" ] && { [ -n "$MIRROR" ] || [ -z "$HAS_PT" ]; }; then
                    validate_trusted_download_url "$PACK_URL"
                    PACK_NAME=$(basename -- "$PACK_URL")
                    validate_safe_asset_name "$PACK_NAME"
                    PACK_SHA=$(find_sha256_in_release_json "$NET_JSON" "$PACK_NAME")
                    PACK_ZIP="$CACHE_DIR/$PACK_NAME"
                    download_with_verify "$PACK_URL" "$PACK_ZIP" "$PACK_SHA"
                    W_EXT="$WORK_DIR/w_extract"
                    mkdir -p -- "$W_EXT"
                    extract_zip "$PACK_ZIP" "$W_EXT"
                    find "$W_EXT" -name "*.pt" -exec cp -f -- {} "$MODELS_DIR/" \;
                else
                    ROLES="ironclad,silent,defect,regent,necrobinder,fool"
                fi
            fi

            if [ "$ROLES" != "all" ]; then
                OLD_IFS="$IFS"
                IFS=','
                for role in $ROLES; do
                    IFS="$OLD_IFS"
                    PREFIX=$(printf '%s' "$role" | tr '[:lower:]' '[:upper:]' | tr -d ' ')
                    PT_URL=$(grep -Eio "\"browser_download_url\"[[:space:]]*:[[:space:]]*\"[^\"]*/${PREFIX}-[^\"]*\.pt\"" "$NET_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' || true)
                    if [ -n "$PT_URL" ]; then
                        validate_trusted_download_url "$PT_URL"
                        PT_NAME=$(basename -- "$PT_URL")
                        validate_safe_asset_name "$PT_NAME"
                        PT_SHA=$(find_sha256_in_release_json "$NET_JSON" "$PT_NAME")
                        HF_URLS=""
                        for hf_base in $HF_WEIGHTS_MIRRORS; do
                            HF_URLS="$HF_URLS ${hf_base}/${PT_NAME}?download=true"
                        done
                        download_with_verify "$PT_URL" "$MODELS_DIR/$PT_NAME" "$PT_SHA" "$HF_URLS"
                        # Clean up older weight files for the same role
                        for old_pt in "$MODELS_DIR"/*.pt; do
                            [ -f "$old_pt" ] || continue
                            old_name=$(basename -- "$old_pt")
                            if [ "$old_name" != "$PT_NAME" ] && printf '%s' "$old_name" | grep -Eiq "^${PREFIX}-.*\.pt$"; then
                                rm -f -- "$old_pt"
                                echo "[OK] Removed outdated weight file: $old_name"
                            fi
                        done
                    else
                        echo "[WARN] No .pt asset found for role: $role"
                    fi
                done
                IFS="$OLD_IFS"
            fi
        fi
        echo "[OK] Weights installed to $MODELS_DIR"
        norm_m="${MODELS_DIR%/}"
        norm_def="${DEFAULT_MODELS_DIR%/}"
        norm_mod_m="${MODS_DIR%/}/SpireAdvisor/models"
        if [ -n "$norm_m" ] && [ "$norm_m" != "$norm_def" ] && [ "$norm_m" != "$norm_mod_m" ]; then
            if [ "$UI_LANG" = "zh" ]; then
                echo "[NOTICE] 您选择了自定义模型目录 ($MODELS_DIR)。请确保在 SpireAdvisor 游戏内设置或 SpireAdvisor.config.json 中指向该路径。"
            else
                echo "[NOTICE] Custom models directory selected ($MODELS_DIR). Please ensure SpireAdvisor in-game settings or SpireAdvisor.config.json points to this path."
            fi
        fi
    fi
fi

# Clean up stale cached release archives after successful install
if [ -d "$CACHE_DIR" ]; then
    KEEP_ADV_ZIP=""
    [ -n "${ADV_NAME:-}" ] && KEEP_ADV_ZIP="$ADV_NAME"
    KEEP_PACK_ZIP=""
    [ -n "${PACK_NAME:-}" ] && KEEP_PACK_ZIP="$PACK_NAME"
    for cached_zip in "$CACHE_DIR"/*.zip; do
        [ -f "$cached_zip" ] || continue
        cz_name=$(basename -- "$cached_zip")
        case "$cz_name" in
            SpireAdvisor-v*.zip)
                [ "$cz_name" = "$KEEP_ADV_ZIP" ] || rm -f -- "$cached_zip"
                ;;
            STS2-*.zip)
                [ "$cz_name" = "$KEEP_PACK_ZIP" ] || rm -f -- "$cached_zip"
                ;;
        esac
    done
fi
