#!/bin/sh
# One-click release installer / updater / uninstaller for SpireAdvisor & SpireNet (macOS & Linux).
# Downloads official prebuilt releases from YuuLuo/spire-advisor and YuuLuo/spirenet,
# verifies SHA-256 checksums, checks game version, and installs without touching other mods.
set -eu

GAME_DIR=""
MODELS_DIR=""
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
  --game-dir PATH          Path to SlayTheSpire2.app (macOS) or game folder (Linux)
  --models-dir PATH        Target directory for .pt weights
  --roles LIST             Comma-separated roles (all, none, ironclad,silent,defect,regent,necrobinder,fool)
  --advisor-tag TAG        SpireAdvisor release tag (default: latest)
  --weights-tag TAG        SpireNet release tag (default: latest)
  --mirror PREFIX          Optional GitHub download mirror prefix (e.g. https://gh-proxy.com/)
  --local-advisor-zip PATH Offline SpireAdvisor release zip
  --local-weights PATH     Offline weights zip, .pt file, or folder
  --lang zh|en             UI language (default: auto-detect)
  --force                  Force reinstall / redownload even if already up to date
  --skip-version-check     Skip release_info.json version verification
  --uninstall              Uninstall SpireAdvisor mod
  --purge-data             With --uninstall, also remove models/config directory
  -y, --yes                Non-interactive mode
  -h, --help               Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --game-dir) GAME_DIR="$2"; shift 2 ;;
        --models-dir) MODELS_DIR="$2"; shift 2 ;;
        --roles) ROLES="$2"; shift 2 ;;
        --advisor-tag) ADVISOR_TAG="$2"; shift 2 ;;
        --weights-tag) WEIGHTS_TAG="$2"; shift 2 ;;
        --mirror) MIRROR="$2"; shift 2 ;;
        --local-advisor-zip) LOCAL_ADVISOR_ZIP="$2"; shift 2 ;;
        --local-weights) LOCAL_WEIGHTS_PATH="$2"; shift 2 ;;
        --lang) LANG_OPT="$2"; shift 2 ;;
        --force) FORCE=1; shift 1 ;;
        --skip-version-check) SKIP_VERSION_CHECK=1; shift 1 ;;
        --uninstall) UNINSTALL=1; shift 1 ;;
        --purge-data) PURGE_DATA=1; shift 1 ;;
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

msg() {
    key="$1"
    if [ "$UI_LANG" = "zh" ]; then
        case "$key" in
            already_installed) printf '检测到 SpireAdvisor (%s) 及模型权重均已安装且是最新版：\n' "${2:-}" ;;
            menu_1) printf '  [1] 保持现状并退出（推荐，直接按回车即可）\n' ;;
            menu_2) printf '  [2] 强制重新安装 / 修复（如遇异常或闪退可选此项）\n' ;;
            menu_3) printf '  [3] 卸载 SpireAdvisor\n' ;;
            menu_prompt) printf '请输入选项 [1-3，默认 1]: ' ;;
            menu_keep) printf '[OK] 已保持现状，未做改动。\n' ;;
            menu_invalid) printf '[WARN] 无效选项，已退出。\n' ;;
            mod_up_to_date) printf '[OK] Mod 已是最新版本 (%s) 且文件完整。\n' "${2:-}" ;;
            skip_mod) printf '[OK] 跳过 Mod 覆盖（已是最新 %s）。\n' "${2:-}" ;;
            skip_weights) printf '[OK] 跳过权重下载（本地 .pt 均已通过校验）。\n' ;;
            repairing_mod) printf '[WARN] 检测到本地 Mod 文件不完整或版本过旧，将自动修复/升级...\n' ;;
            uninstall_done) printf '[OK] SpireAdvisor 已卸载。\n' ;;
        esac
    else
        case "$key" in
            already_installed) printf 'SpireAdvisor (%s) and model weights are already installed and up to date:\n' "${2:-}" ;;
            menu_1) printf '  [1] Keep current installation and exit (recommended, press Enter)\n' ;;
            menu_2) printf '  [2] Force reinstall / repair (choose this if experiencing issues)\n' ;;
            menu_3) printf '  [3] Uninstall SpireAdvisor\n' ;;
            menu_prompt) printf 'Choose an option [1-3, default 1]: ' ;;
            menu_keep) printf '[OK] Kept existing installation without changes.\n' ;;
            menu_invalid) printf '[WARN] Invalid choice, exiting.\n' ;;
            mod_up_to_date) printf '[OK] Mod is already up to date (%s) and intact.\n' "${2:-}" ;;
            skip_mod) printf '[OK] Skipped mod reinstall (already on %s).\n' "${2:-}" ;;
            skip_weights) printf '[OK] Skipped weights download (all local .pt files verified).\n' ;;
            repairing_mod) printf '[WARN] Detected incomplete or outdated local mod files; repairing/upgrading...\n' ;;
            uninstall_done) printf '[OK] SpireAdvisor uninstalled.\n' ;;
        esac
    fi
}

if [ -z "$MODELS_DIR" ]; then
    if [ "$OS_NAME" = "Darwin" ]; then
        MODELS_DIR="$HOME/Library/Application Support/SpireAdvisor/models"
    else
        MODELS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/SpireAdvisor/models"
    fi
fi

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print tolower($1)}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print tolower($1)}'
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
        DEFAULT_APP="$HOME/Library/Application Support/Steam/steamapps/common/Slay the Spire 2/SlayTheSpire2.app"
        if [ -d "$DEFAULT_APP/Contents/MacOS" ]; then
            printf '%s\n' "$DEFAULT_APP"
            return
        fi
    else
        for cand in \
            "$HOME/.local/share/Steam/steamapps/common/Slay the Spire 2" \
            "$HOME/.steam/steam/steamapps/common/Slay the Spire 2"; do
            if [ -f "$cand/release_info.json" ]; then
                printf '%s\n' "$cand"
                return
            fi
        done
    fi
    echo "Error: could not auto-detect Slay the Spire 2. Pass --game-dir explicitly." >&2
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
        rm -rf -- "$(dirname "$MODELS_DIR")"
        echo "[OK] Purged $(dirname "$MODELS_DIR")"
    fi
    msg uninstall_done
}

if [ "$UNINSTALL" -eq 1 ]; then
    do_uninstall
    exit 0
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/spire-advisor-XXXXXX")
CACHE_DIR="${TMPDIR:-/tmp}/spire-advisor-cache"
mkdir -p -- "$CACHE_DIR"
cleanup() { rm -rf -- "$WORK_DIR"; }
trap cleanup EXIT

BUILTIN_MIRRORS="https://gh-proxy.com/ https://v4.gh-proxy.org/ https://ghfast.top/ https://ghproxy.net/"
HF_WEIGHTS_MIRRORS="https://hf-mirror.com/Losmus/spirenet-sts2/resolve/main https://huggingface.co/Losmus/spirenet-sts2/resolve/main"

fetch_json() {
    url="$1"
    out="$2"
    if [ -n "$MIRROR" ]; then
        curl -fsSL --connect-timeout 15 -H "User-Agent: spire-advisor-installer" -H "Accept: application/vnd.github+json" "${MIRROR%/}/$url" -o "$out"
        return
    fi
    if curl -fsSL --connect-timeout 15 -H "User-Agent: spire-advisor-installer" -H "Accept: application/vnd.github+json" "$url" -o "$out" 2>/dev/null; then
        return
    fi
    for m in $BUILTIN_MIRRORS; do
        echo "[WARN] Direct API failed; trying built-in mirror $m ..."
        if curl -fsSL --connect-timeout 15 -H "User-Agent: spire-advisor-installer" -H "Accept: application/vnd.github+json" "${m%/}/$url" -o "$out" 2>/dev/null; then
            return
        fi
    done
    echo "Error: failed to fetch release metadata from $url" >&2
    exit 1
}

try_single_download() {
    final_url="$1"
    dest="$2"
    curl -fL -C - --connect-timeout 15 --retry 2 --retry-delay 2 -o "$dest" "$final_url" && return 0
    rm -f -- "$dest"
    curl -fL --connect-timeout 15 --retry 2 --retry-delay 2 -o "$dest" "$final_url"
}

download_with_verify() {
    url="$1"
    dest="$2"
    expected_sha="$3"
    preferred_urls="${4:-}"
    if [ "$FORCE" -eq 0 ] && [ -f "$dest" ] && [ -n "$expected_sha" ]; then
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
        if [ -n "$expected_sha" ]; then
            actual=$(sha256_file "$dest")
            [ "$actual" = "$expected_sha" ] || { rm -f -- "$dest"; echo "Error: SHA-256 mismatch" >&2; exit 1; }
            echo "[OK] SHA-256 verified: $actual"
        fi
        return
    fi

    for pu in $preferred_urls; do
        if try_single_download "$pu" "$dest"; then
            if [ -n "$expected_sha" ]; then
                actual=$(sha256_file "$dest")
                if [ "$actual" = "$expected_sha" ]; then
                    echo "[OK] SHA-256 verified: $actual"
                    return
                fi
                echo "[WARN] SHA-256 mismatch from $pu; discarding."
                rm -f -- "$dest"
            else
                return
            fi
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
            if [ -n "$expected_sha" ]; then
                actual=$(sha256_file "$dest")
                if [ "$actual" = "$expected_sha" ]; then
                    echo "[OK] SHA-256 verified: $actual"
                    return
                fi
                echo "[WARN] SHA-256 mismatch from $final_url; discarding."
                rm -f -- "$dest"
            else
                return
            fi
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
    if [ ! -f "$RELEASE_INFO" ]; then
        echo "Error: missing $RELEASE_INFO" >&2
        exit 1
    fi
    if ! grep -Eq "\"version\"[[:space:]]*:[[:space:]]*\"$expected\"" "$RELEASE_INFO"; then
        echo "Error: game version mismatch in $RELEASE_INFO (expected $expected)" >&2
        exit 1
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
    # Extract "<64-hex> <file>.pt" pairs from release body
    pt_list="$WORK_DIR/pt_checksums.txt"
    grep -Eo '[0-9a-fA-F]{64}[[:space:]]+[^[:space:]`"]+\.pt' "$net_json" | awk '{print tolower($1), $2}' > "$pt_list" || true
    [ -s "$pt_list" ] || return 1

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
            line=$(grep -E " ${PREFIX}-" "$pt_list" | head -n1 || true)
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

# Resolve SpireAdvisor release info
ADVISOR_ZIP="$LOCAL_ADVISOR_ZIP"
EXPECTED_VER="v0.114.0"
TARGET_MOD_VER=""
ADV_URL=""
ADV_NAME=""
ADV_SHA=""

if [ -z "$ADVISOR_ZIP" ]; then
    if [ "$ADVISOR_TAG" = "latest" ]; then
        API_URL="https://api.github.com/repos/YuuLuo/spire-advisor/releases/latest"
    else
        API_URL="https://api.github.com/repos/YuuLuo/spire-advisor/releases/tags/$ADVISOR_TAG"
    fi
    ADV_JSON="$WORK_DIR/adv.json"
    fetch_json "$API_URL" "$ADV_JSON"
    ADV_URL=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*SpireAdvisor-v[^"]*-STS2-[^"]*\.zip"' "$ADV_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
    if [ -z "$ADV_URL" ]; then
        echo "Error: could not find SpireAdvisor release zip." >&2
        exit 1
    fi
    ADV_NAME=$(basename "$ADV_URL")
    TARGET_MOD_VER=$(printf '%s' "$ADV_NAME" | sed -n 's/SpireAdvisor-v\([^-]*\)-STS2-.*/\1/p')
    EXPECTED_VER=$(printf '%s' "$ADV_NAME" | sed -n 's/.*STS2-\(v[0-9.]*\)\.zip/\1/p')
    [ -n "$EXPECTED_VER" ] || EXPECTED_VER="v0.114.0"
    ADV_SHA=$(grep -E "$ADV_NAME" "$ADV_JSON" | grep -Eo '[0-9a-fA-F]{64}' | head -n1 | tr '[:upper:]' '[:lower:]' || true)
    ADVISOR_ZIP="$CACHE_DIR/$ADV_NAME"
else
    TARGET_MOD_VER=$(basename "$ADVISOR_ZIP" | sed -n 's/SpireAdvisor-v\([^-]*\)-STS2-.*/\1/p')
    VER_MATCH=$(basename "$ADVISOR_ZIP" | sed -n 's/.*STS2-\(v[0-9.]*\)\.zip/\1/p')
    [ -n "$VER_MATCH" ] && EXPECTED_VER="$VER_MATCH"
fi

check_game_version "$EXPECTED_VER"

NET_JSON="$WORK_DIR/net.json"
if [ "$ROLES" != "none" ] && [ -z "$LOCAL_WEIGHTS_PATH" ]; then
    if [ "$WEIGHTS_TAG" = "latest" ]; then
        NET_API="https://api.github.com/repos/YuuLuo/spirenet/releases/latest"
    else
        NET_API="https://api.github.com/repos/YuuLuo/spirenet/releases/tags/$WEIGHTS_TAG"
    fi
    fetch_json "$NET_API" "$NET_JSON"
fi

MOD_OK=0
if check_mod_up_to_date "$TARGET_MOD_VER"; then MOD_OK=1; fi

WEIGHTS_OK=0
if [ "$ROLES" = "none" ]; then
    WEIGHTS_OK=1
elif [ -z "$LOCAL_WEIGHTS_PATH" ] && check_weights_up_to_date "$NET_JSON"; then
    WEIGHTS_OK=1
fi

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
    msg menu_prompt
    read -r CHOICE || CHOICE="1"
    [ -n "$CHOICE" ] || CHOICE="1"
    case "$CHOICE" in
        1) msg menu_keep; exit 0 ;;
        2) FORCE=1 ;;
        3) do_uninstall; exit 0 ;;
        *) msg menu_invalid; exit 0 ;;
    esac
fi

extract_zip() {
    zip_file="$1"
    dest_dir="$2"
    if command -v unzip >/dev/null 2>&1; then
        unzip -q "$zip_file" -d "$dest_dir"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -m zipfile -e "$zip_file" "$dest_dir"
    else
        echo "Error: neither unzip nor python3 found to extract $zip_file." >&2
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
    fi
    if [ -n "$SAVED_MODELS" ] && [ -d "$SAVED_MODELS" ]; then
        rm -rf -- "$TARGET_MOD/models"
        mv -- "$SAVED_MODELS" "$TARGET_MOD/models"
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
            if [ -d "$LOCAL_WEIGHTS_PATH" ]; then
                find "$LOCAL_WEIGHTS_PATH" -maxdepth 1 -name "*.pt" -exec cp -f {} "$MODELS_DIR/" \;
            elif [ "${LOCAL_WEIGHTS_PATH%.zip}" != "$LOCAL_WEIGHTS_PATH" ]; then
                W_EXT="$WORK_DIR/w_extract"
                mkdir -p -- "$W_EXT"
                extract_zip "$LOCAL_WEIGHTS_PATH" "$W_EXT"
                find "$W_EXT" -name "*.pt" -exec cp -f {} "$MODELS_DIR/" \;
            else
                cp -f -- "$LOCAL_WEIGHTS_PATH" "$MODELS_DIR/"
            fi
        else
            if [ "$ROLES" = "all" ]; then
                HAS_PT=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*\.pt"' "$NET_JSON" | head -n1 || true)
                PACK_URL=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*STS2-[^"]*\.zip"' "$NET_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' || true)
                if [ -n "$PACK_URL" ] && { [ -n "$MIRROR" ] || [ -z "$HAS_PT" ]; }; then
                    PACK_NAME=$(basename "$PACK_URL")
                    PACK_SHA=$(grep -E "$PACK_NAME" "$NET_JSON" | grep -Eo '[0-9a-fA-F]{64}' | head -n1 | tr '[:upper:]' '[:lower:]' || true)
                    PACK_ZIP="$CACHE_DIR/$PACK_NAME"
                    download_with_verify "$PACK_URL" "$PACK_ZIP" "$PACK_SHA"
                    W_EXT="$WORK_DIR/w_extract"
                    mkdir -p -- "$W_EXT"
                    extract_zip "$PACK_ZIP" "$W_EXT"
                    find "$W_EXT" -name "*.pt" -exec cp -f {} "$MODELS_DIR/" \;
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
                    PT_URL=$(grep -Eo "\"browser_download_url\"[[:space:]]*:[[:space:]]*\"[^\"]*/${PREFIX}-[^\"]*\.pt\"" "$NET_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/' || true)
                    if [ -n "$PT_URL" ]; then
                        PT_NAME=$(basename "$PT_URL")
                        PT_SHA=$(grep -E "$PT_NAME" "$NET_JSON" | grep -Eo '[0-9a-fA-F]{64}' | head -n1 | tr '[:upper:]' '[:lower:]' || true)
                        HF_URLS=""
                        for hf_base in $HF_WEIGHTS_MIRRORS; do
                            HF_URLS="$HF_URLS ${hf_base}/${PT_NAME}?download=true"
                        done
                        download_with_verify "$PT_URL" "$MODELS_DIR/$PT_NAME" "$PT_SHA" "$HF_URLS"
                    else
                        echo "[WARN] No .pt asset found for role: $role"
                    fi
                done
                IFS="$OLD_IFS"
            fi
        fi
        echo "[OK] Weights installed to $MODELS_DIR"
    fi
fi
