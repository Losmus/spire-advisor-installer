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
SKIP_VERSION_CHECK=0
UNINSTALL=0
PURGE_DATA=0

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
  --skip-version-check     Skip release_info.json version verification
  --uninstall              Uninstall SpireAdvisor mod
  --purge-data             With --uninstall, also remove models/config directory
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
        --skip-version-check) SKIP_VERSION_CHECK=1; shift 1 ;;
        --uninstall) UNINSTALL=1; shift 1 ;;
        --purge-data) PURGE_DATA=1; shift 1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

OS_NAME=$(uname -s)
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

if [ "$UNINSTALL" -eq 1 ]; then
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
    exit 0
fi

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/spire-advisor-XXXXXX")
CACHE_DIR="${TMPDIR:-/tmp}/spire-advisor-cache"
mkdir -p -- "$CACHE_DIR"
cleanup() { rm -rf -- "$WORK_DIR"; }
trap cleanup EXIT

fetch_json() {
    curl -fsSL -H "User-Agent: spire-advisor-installer" -H "Accept: application/vnd.github+json" "$1"
}

download_with_verify() {
    url="$1"
    dest="$2"
    expected_sha="$3"
    if [ -n "$MIRROR" ]; then
        url="${MIRROR%/}/$url"
    fi
    if [ -f "$dest" ] && [ -n "$expected_sha" ]; then
        actual=$(sha256_file "$dest")
        if [ "$actual" = "$expected_sha" ]; then
            echo "[OK] Cached file verified: $(basename "$dest")"
            return
        fi
    fi
    curl -fL -C - --retry 5 --retry-delay 3 -o "$dest" "$url" || {
        rm -f -- "$dest"
        curl -fL --retry 5 --retry-delay 3 -o "$dest" "$url"
    }
    if [ -n "$expected_sha" ]; then
        actual=$(sha256_file "$dest")
        if [ "$actual" != "$expected_sha" ]; then
            rm -f -- "$dest"
            echo "Error: SHA-256 mismatch for $(basename "$dest")" >&2
            exit 1
        fi
        echo "[OK] SHA-256 verified: $actual"
    fi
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

# Resolve SpireAdvisor zip
ADVISOR_ZIP="$LOCAL_ADVISOR_ZIP"
EXPECTED_VER="v0.114.0"
if [ -z "$ADVISOR_ZIP" ]; then
    if [ "$ADVISOR_TAG" = "latest" ]; then
        API_URL="https://api.github.com/repos/YuuLuo/spire-advisor/releases/latest"
    else
        API_URL="https://api.github.com/repos/YuuLuo/spire-advisor/releases/tags/$ADVISOR_TAG"
    fi
    ADV_JSON="$WORK_DIR/adv.json"
    fetch_json "$API_URL" > "$ADV_JSON"
    ADV_URL=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*SpireAdvisor-v[^"]*-STS2-[^"]*\.zip"' "$ADV_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
    if [ -z "$ADV_URL" ]; then
        echo "Error: could not find SpireAdvisor release zip." >&2
        exit 1
    fi
    ADV_NAME=$(basename "$ADV_URL")
    EXPECTED_VER=$(printf '%s' "$ADV_NAME" | sed -n 's/.*STS2-\(v[0-9.]*\)\.zip/\1/p')
    [ -n "$EXPECTED_VER" ] || EXPECTED_VER="v0.114.0"
    check_game_version "$EXPECTED_VER"
    ADV_SHA=$(grep -E "$ADV_NAME" "$ADV_JSON" | grep -Eo '[0-9a-fA-F]{64}' | head -n1 | tr '[:upper:]' '[:lower:]' || true)
    ADVISOR_ZIP="$CACHE_DIR/$ADV_NAME"
    download_with_verify "$ADV_URL" "$ADVISOR_ZIP" "$ADV_SHA"
else
    check_game_version "$EXPECTED_VER"
fi

# Extract and install mod preserving config & models
ADV_EXTRACT="$WORK_DIR/adv_extract"
mkdir -p -- "$ADV_EXTRACT"
unzip -q "$ADVISOR_ZIP" -d "$ADV_EXTRACT"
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

# Weights
if [ "$ROLES" != "none" ]; then
    mkdir -p -- "$MODELS_DIR"
    if [ -n "$LOCAL_WEIGHTS_PATH" ]; then
        if [ -d "$LOCAL_WEIGHTS_PATH" ]; then
            find "$LOCAL_WEIGHTS_PATH" -maxdepth 1 -name "*.pt" -exec cp -f {} "$MODELS_DIR/" \;
        elif [ "${LOCAL_WEIGHTS_PATH%.zip}" != "$LOCAL_WEIGHTS_PATH" ]; then
            W_EXT="$WORK_DIR/w_extract"
            mkdir -p -- "$W_EXT"
            unzip -q "$LOCAL_WEIGHTS_PATH" -d "$W_EXT"
            find "$W_EXT" -name "*.pt" -exec cp -f {} "$MODELS_DIR/" \;
        else
            cp -f -- "$LOCAL_WEIGHTS_PATH" "$MODELS_DIR/"
        fi
    else
        if [ "$WEIGHTS_TAG" = "latest" ]; then
            NET_API="https://api.github.com/repos/YuuLuo/spirenet/releases/latest"
        else
            NET_API="https://api.github.com/repos/YuuLuo/spirenet/releases/tags/$WEIGHTS_TAG"
        fi
        NET_JSON="$WORK_DIR/net.json"
        fetch_json "$NET_API" > "$NET_JSON"
        if [ "$ROLES" = "all" ]; then
            PACK_URL=$(grep -Eo '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*STS2-[^"]*\.zip"' "$NET_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
            PACK_NAME=$(basename "$PACK_URL")
            PACK_SHA=$(grep -E "$PACK_NAME" "$NET_JSON" | grep -Eo '[0-9a-fA-F]{64}' | head -n1 | tr '[:upper:]' '[:lower:]' || true)
            PACK_ZIP="$CACHE_DIR/$PACK_NAME"
            download_with_verify "$PACK_URL" "$PACK_ZIP" "$PACK_SHA"
            W_EXT="$WORK_DIR/w_extract"
            mkdir -p -- "$W_EXT"
            unzip -q "$PACK_ZIP" -d "$W_EXT"
            find "$W_EXT" -name "*.pt" -exec cp -f {} "$MODELS_DIR/" \;
        else
            OLD_IFS="$IFS"
            IFS=','
            for role in $ROLES; do
                IFS="$OLD_IFS"
                PREFIX=$(printf '%s' "$role" | tr '[:lower:]' '[:upper:]' | tr -d ' ')
                PT_URL=$(grep -Eo "\"browser_download_url\"[[:space:]]*:[[:space:]]*\"[^\"]*/${PREFIX}-[^\"]*\.pt\"" "$NET_JSON" | head -n1 | sed 's/.*"browser_download_url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
                if [ -n "$PT_URL" ]; then
                    PT_NAME=$(basename "$PT_URL")
                    PT_SHA=$(grep -E "$PT_NAME" "$NET_JSON" | grep -Eo '[0-9a-fA-F]{64}' | head -n1 | tr '[:upper:]' '[:lower:]' || true)
                    download_with_verify "$PT_URL" "$MODELS_DIR/$PT_NAME" "$PT_SHA"
                else
                    echo "[WARN] No .pt asset found for role: $role"
                fi
            done
            IFS="$OLD_IFS"
        fi
    fi
    echo "[OK] Weights installed to $MODELS_DIR"
fi
