#!/bin/sh
# Offline smoke tests for install.sh (POSIX sh, no network calls).
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/.." && pwd)
INSTALLER="$REPO_ROOT/install.sh"

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/sa-sh-test-XXXXXX")
cleanup() { rm -rf -- "$TMP_ROOT"; }
trap cleanup EXIT

# Isolate HOME / XDG dirs so --purgedata never touches real user data
export HOME="$TMP_ROOT/fake_home"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
mkdir -p -- "$HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME"

assert_exists() {
    [ -e "$1" ] || { echo "ASSERTION FAILED: expected $1 to exist" >&2; exit 1; }
}

assert_not_exists() {
    [ ! -e "$1" ] || { echo "ASSERTION FAILED: expected $1 not to exist" >&2; exit 1; }
}

# Build synthetic release zips using python3 or zip
PKG_SRC="$TMP_ROOT/pkg_src/SpireAdvisor-v1.7.4-STS2-v0.114.0/mod/SpireAdvisor"
mkdir -p -- "$PKG_SRC/server" "$PKG_SRC/vocab"
printf 'dummy-dll' > "$PKG_SRC/SpireAdvisor.dll"
printf '{"id":"SpireAdvisor","version":"1.7.4"}' > "$PKG_SRC/SpireAdvisor.json"
printf '# dummy' > "$PKG_SRC/server/advisor_server.py"
printf '{}' > "$PKG_SRC/vocab/vocab.json"

W_SRC="$TMP_ROOT/w_src"
mkdir -p -- "$W_SRC"
printf 'dummy-pt-1' > "$W_SRC/IRONCLAD-test.pt"
printf 'dummy-pt-2' > "$W_SRC/SILENT-test.pt"

ADV_ZIP="$TMP_ROOT/SpireAdvisor-v1.7.4-STS2-v0.114.0.zip"
W_ZIP="$TMP_ROOT/weights.zip"

if command -v zip >/dev/null 2>&1; then
    (cd "$TMP_ROOT/pkg_src" && zip -qr "$ADV_ZIP" .)
    (cd "$W_SRC" && zip -qr "$W_ZIP" .)
else
    python3 - "$TMP_ROOT/pkg_src" "$ADV_ZIP" "$W_SRC" "$W_ZIP" <<'PY'
import pathlib, sys, zipfile
def pack(src_dir, out_zip):
    src = pathlib.Path(src_dir)
    with zipfile.ZipFile(out_zip, "w") as zf:
        for p in src.rglob("*"):
            if p.is_file():
                zf.write(p, p.relative_to(src))
pack(sys.argv[1], sys.argv[2])
pack(sys.argv[3], sys.argv[4])
PY
fi

GAME_DIR="$TMP_ROOT/FakeGame"
OTHER_MOD="$GAME_DIR/mods/OtherMod"
mkdir -p -- "$OTHER_MOD"
printf 'untouched' > "$OTHER_MOD/keep.txt"
printf '{"version":"v0.114.0","commit":"a7b9a9c0"}' > "$GAME_DIR/release_info.json"

APP_DATA="$TMP_ROOT/AppData/SpireAdvisor"
MODELS_DIR="$APP_DATA/models"

echo "[Test 1] Fresh offline install..."
sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --localweightspath "$W_ZIP" --lang en --yes
assert_exists "$GAME_DIR/mods/SpireAdvisor/SpireAdvisor.dll"
assert_exists "$MODELS_DIR/IRONCLAD-test.pt"
assert_exists "$MODELS_DIR/SILENT-test.pt"
assert_exists "$OTHER_MOD/keep.txt"

echo "[Test 2] Smart skip & --force reinstall..."
printf '{"scan_interval_ms":99}' > "$GAME_DIR/mods/SpireAdvisor/SpireAdvisor.config.json"
mkdir -p -- "$GAME_DIR/mods/SpireAdvisor/models"
printf 'keep-me' > "$GAME_DIR/mods/SpireAdvisor/models/custom.pt"
printf 'skip-check' > "$GAME_DIR/mods/SpireAdvisor/sentinel.txt"

sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --roles none --lang zh --yes
assert_exists "$GAME_DIR/mods/SpireAdvisor/sentinel.txt"

sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --roles none --force --lang en --yes
assert_not_exists "$GAME_DIR/mods/SpireAdvisor/sentinel.txt"
grep -q '99' "$GAME_DIR/mods/SpireAdvisor/SpireAdvisor.config.json"
assert_exists "$GAME_DIR/mods/SpireAdvisor/models/custom.pt"

echo "[Test 3] Broken install auto-repair..."
rm -f -- "$GAME_DIR/mods/SpireAdvisor/server/advisor_server.py"
sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --roles none --lang zh --yes
assert_exists "$GAME_DIR/mods/SpireAdvisor/server/advisor_server.py"

echo "[Test 4] Version mismatch rejection..."
printf '{"version":"v0.999.0","commit":"deadbeef"}' > "$GAME_DIR/release_info.json"
if sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --roles none --yes 2>/dev/null; then
    echo "ASSERTION FAILED: version mismatch must fail" >&2
    exit 1
fi

echo "[Test 5] Uninstall & --purgedata..."
sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --uninstall --yes
assert_not_exists "$GAME_DIR/mods/SpireAdvisor"
assert_exists "$MODELS_DIR/IRONCLAD-test.pt"
assert_exists "$OTHER_MOD/keep.txt"

# Sentinel in default user data dir must survive custom --modelsdir purge
OS_NAME_T=$(uname -s 2>/dev/null || echo "")
if [ "$OS_NAME_T" = "Darwin" ]; then
    FAKE_DEFAULT_DATA="$HOME/Library/Application Support/SpireAdvisor"
else
    FAKE_DEFAULT_DATA="$XDG_DATA_HOME/SpireAdvisor"
fi
mkdir -p -- "$FAKE_DEFAULT_DATA/models"
printf 'keep-default' > "$FAKE_DEFAULT_DATA/models/sentinel.pt"

sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --uninstall --purgedata --yes
assert_not_exists "$APP_DATA"
assert_exists "$FAKE_DEFAULT_DATA/models/sentinel.pt"

echo "[Test 6] Pre-flight writability check..."
printf '{"version":"v0.114.0","commit":"a7b9a9c0"}' > "$GAME_DIR/release_info.json"
BLOCKER_FILE="$TMP_ROOT/not_a_dir.txt"
printf 'blocker' > "$BLOCKER_FILE"
if sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$BLOCKER_FILE/models" --localadvisorzip "$ADV_ZIP" --localweightspath "$W_ZIP" --lang en --yes 2>/dev/null; then
    echo "ASSERTION FAILED: non-writable models-dir must fail" >&2
    exit 1
fi

echo "[Test 7] Interactive move models & uninstall models only..."
# First install fresh into MODELS_DIR
sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --localweightspath "$W_ZIP" --lang en --yes
# Interactive run with --modelsdir specified: choose 3 (move), then 3 (custom), then NEW_MODELS_DIR
NEW_MODELS_DIR="$TMP_ROOT/MovedModels/models"
printf '3\n3\n%s\n' "$NEW_MODELS_DIR" | sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$MODELS_DIR" --localadvisorzip "$ADV_ZIP" --roles none --lang en
assert_not_exists "$MODELS_DIR"
assert_exists "$NEW_MODELS_DIR/IRONCLAD-test.pt"
assert_exists "$NEW_MODELS_DIR/SILENT-test.pt"

# Interactive run pointing to NEW_MODELS_DIR: choose 4 (uninstall models only)
printf '4\n' | sh "$INSTALLER" --gamedir "$GAME_DIR" --modelsdir "$NEW_MODELS_DIR" --localadvisorzip "$ADV_ZIP" --roles none --lang en
assert_not_exists "$NEW_MODELS_DIR"
assert_exists "$GAME_DIR/mods/SpireAdvisor/SpireAdvisor.dll"

echo "[Test 8] Security hardening & manifest awk parser..."
# Extract helper functions from install.sh for unit testing
SEC_HELPERS="$TMP_ROOT/sec_helpers.sh"
sed -n '/^validate_safe_asset_name()/,/^fetch_json()/p' "$INSTALLER" | sed '$d' > "$SEC_HELPERS"
# shellcheck source=/dev/null
. "$SEC_HELPERS"

validate_safe_asset_name "SpireAdvisor-v1.7.4-STS2-v0.114.0.zip"
if (validate_safe_asset_name "../evil.zip") 2>/dev/null; then
    echo "ASSERTION FAILED: path traversal name must fail" >&2
    exit 1
fi
if (validate_safe_asset_name "-evil.zip") 2>/dev/null; then
    echo "ASSERTION FAILED: leading-dash asset name must fail" >&2
    exit 1
fi
validate_mirror "https://gh-proxy.com/"
for bad_m in "http://gh-proxy.com/" "file:///etc/passwd" "-K/tmp/cfg" "https://a.com/ b"; do
    if (validate_mirror "$bad_m") 2>/dev/null; then
        echo "ASSERTION FAILED: invalid mirror '$bad_m' must fail" >&2
        exit 1
    fi
done
validate_tag "v1.7.4" "--advisortag"
for bad_t in "../evil" "-flag" "v1/v2" ".."; do
    if (validate_tag "$bad_t" "--advisortag") 2>/dev/null; then
        echo "ASSERTION FAILED: invalid tag '$bad_t' must fail" >&2
        exit 1
    fi
done
validate_roles_list "ironclad,silent"
if (validate_roles_list "iron.*") 2>/dev/null; then
    echo "ASSERTION FAILED: invalid role regex must fail" >&2
    exit 1
fi
validate_trusted_download_url "https://github.com/YuuLuo/spire-advisor/releases/download/v1.7.4/a.zip"
if (validate_trusted_download_url "https://evil.com/YuuLuo/a.zip") 2>/dev/null; then
    echo "ASSERTION FAILED: untrusted URL must fail" >&2
    exit 1
fi

SYN_MANIFEST="$TMP_ROOT/checksums.json"
SYN_OUT="$TMP_ROOT/extracted.json"
cat > "$SYN_MANIFEST" <<'EOF'
{
  "generated_at": "2026-12-09T15:00:00Z",
  "repos": {
    "YuuLuo/spire-advisor": {
      "latest": "v1.7.4",
      "releases": {
        "v1.7.4": {
          "assets": {
            "SpireAdvisor-v1.7.4-STS2-v0.114.0.zip": {
              "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
              "url": "https://github.com/YuuLuo/spire-advisor/releases/download/v1.7.4/SpireAdvisor-v1.7.4-STS2-v0.114.0.zip"
            }
          }
        }
      }
    }
  },
  "schema_version": 1
}
EOF
manifest_extract_release_json "$SYN_MANIFEST" "YuuLuo/spire-advisor" "latest" "$SYN_OUT"
grep -q '"tag_name": "v1.7.4"' "$SYN_OUT"
grep -q 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  SpireAdvisor-v1.7.4-STS2-v0.114.0.zip' "$SYN_OUT"

# Unsafe manifest entry must fail even inside negated conditional (no subshell swallow)
BAD_MANIFEST="$TMP_ROOT/bad_checksums.json"
cat > "$BAD_MANIFEST" <<'EOF'
{
  "repos": {
    "YuuLuo/spire-advisor": {
      "latest": "v1.7.4",
      "releases": {
        "v1.7.4": {
          "assets": {
            "../evil.zip": {
              "sha256": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
              "url": "https://github.com/YuuLuo/spire-advisor/releases/download/v1.7.4/evil.zip"
            }
          }
        }
      }
    }
  }
}
EOF
if (manifest_extract_release_json "$BAD_MANIFEST" "YuuLuo/spire-advisor" "latest" "$TMP_ROOT/bad_out.json") 2>/dev/null; then
    echo "ASSERTION FAILED: unsafe manifest asset must fail extraction" >&2
    exit 1
fi

# Single-line GitHub API JSON body multi-file SHA-256 parsing
API_JSON="$TMP_ROOT/api_release.json"
printf '{"tag_name":"v1.0.0","body":"Checksums:\\r\\n1111111111111111111111111111111111111111111111111111111111111111  IRONCLAD-v1.pt\\r\\n2222222222222222222222222222222222222222222222222222222222222222  SILENT-v1.pt\\r\\n"}\n' > "$API_JSON"
GOT_IRON=$(find_sha256_in_release_json "$API_JSON" "IRONCLAD-v1.pt")
GOT_SILENT=$(find_sha256_in_release_json "$API_JSON" "SILENT-v1.pt")
[ "$GOT_IRON" = "1111111111111111111111111111111111111111111111111111111111111111" ] || { echo "ASSERTION FAILED: wrong IRONCLAD sha: $GOT_IRON" >&2; exit 1; }
[ "$GOT_SILENT" = "2222222222222222222222222222222222222222222222222222222222222222" ] || { echo "ASSERTION FAILED: wrong SILENT sha: $GOT_SILENT" >&2; exit 1; }

if command -v openssl >/dev/null 2>&1; then
    openssl genrsa -out "$TMP_ROOT/priv.pem" 2048 >/dev/null 2>&1
    openssl rsa -in "$TMP_ROOT/priv.pem" -pubout -out "$TMP_ROOT/pub.pem" >/dev/null 2>&1
    openssl dgst -sha256 -sign "$TMP_ROOT/priv.pem" -out "$TMP_ROOT/checksums.json.sig" "$SYN_MANIFEST"
    verify_checksums_sig "$SYN_MANIFEST" "$TMP_ROOT/checksums.json.sig" "$TMP_ROOT/pub.pem"
    printf 'tamper' >> "$SYN_MANIFEST"
    if verify_checksums_sig "$SYN_MANIFEST" "$TMP_ROOT/checksums.json.sig" "$TMP_ROOT/pub.pem"; then
        echo "ASSERTION FAILED: tampered checksums.json must fail verification" >&2
        exit 1
    fi
fi

echo "[Test 9] Safe ZIP extraction (Zip Slip & symlink rejection)..."
ZIP_HELPERS="$TMP_ROOT/zip_helpers.sh"
sed -n '/^extract_zip()/,/^}/p' "$INSTALLER" > "$ZIP_HELPERS"
# shellcheck source=/dev/null
. "$ZIP_HELPERS"

EVIL_SLIP_ZIP="$TMP_ROOT/evil_slip.zip"
EVIL_LINK_ZIP="$TMP_ROOT/evil_link.zip"
python3 - "$EVIL_SLIP_ZIP" "$EVIL_LINK_ZIP" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    zf.writestr("../escape.txt", "evil")
with zipfile.ZipFile(sys.argv[2], "w") as zf:
    zi = zipfile.ZipInfo("link.txt")
    zi.create_system = 3
    zi.external_attr = (0o120777 << 16)
    zf.writestr(zi, "/etc/passwd")
PY

if (extract_zip "$EVIL_SLIP_ZIP" "$TMP_ROOT/out_slip") 2>/dev/null; then
    echo "ASSERTION FAILED: Zip Slip entry must be rejected" >&2
    exit 1
fi
if (extract_zip "$EVIL_LINK_ZIP" "$TMP_ROOT/out_link") 2>/dev/null; then
    echo "ASSERTION FAILED: symlink entry in zip must be rejected" >&2
    exit 1
fi

# Windows-style backslash separators must extract safely when normalized, while rejecting traversal
WIN_BS_ZIP="$TMP_ROOT/win_bs.zip"
EVIL_BS_ZIP="$TMP_ROOT/evil_bs.zip"
python3 - "$WIN_BS_ZIP" "$EVIL_BS_ZIP" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    zf.writestr("pkg\\mod\\SpireAdvisor\\SpireAdvisor.dll", "ok-dll")
with zipfile.ZipFile(sys.argv[2], "w") as zf:
    zf.writestr("pkg\\..\\escape.txt", "evil")
PY
mkdir -p -- "$TMP_ROOT/out_win_bs"
extract_zip "$WIN_BS_ZIP" "$TMP_ROOT/out_win_bs"
assert_exists "$TMP_ROOT/out_win_bs/pkg/mod/SpireAdvisor/SpireAdvisor.dll"
if (extract_zip "$EVIL_BS_ZIP" "$TMP_ROOT/out_evil_bs") 2>/dev/null; then
    echo "ASSERTION FAILED: backslash traversal entry in zip must be rejected" >&2
    exit 1
fi

echo "[Test 10] Canonical same-dir move protection & upgrade rollback..."
SAME_DIR_SRC="$TMP_ROOT/SameDirTest/models"
mkdir -p -- "$SAME_DIR_SRC"
printf 'keep-pt' > "$SAME_DIR_SRC/IRONCLAD-same.pt"
# Run same_dir_path + move_models_dir via extracted helpers
MOVE_HELPERS="$TMP_ROOT/move_helpers.sh"
sed -n '/^count_pt_files()/,/^uninstall_models_only()/p' "$INSTALLER" | sed '$d' > "$MOVE_HELPERS"
(
    msg() { :; }
    assert_dir_writable() { :; }
    # shellcheck source=/dev/null
    . "$MOVE_HELPERS"
    move_models_dir "$SAME_DIR_SRC" "$SAME_DIR_SRC/../models"
)
assert_exists "$SAME_DIR_SRC/IRONCLAD-same.pt"

# Verify cleanup() restores SAVED_MODELS and SAVED_CFG on aborted upgrade
RB_WORK="$TMP_ROOT/rb_work"
RB_MOD="$TMP_ROOT/rb_target_mod"
mkdir -p -- "$RB_WORK/saved_models"
printf 'saved-model' > "$RB_WORK/saved_models/IRONCLAD-rb.pt"
printf '{"saved":1}' > "$RB_WORK/SpireAdvisor.config.json"
# shellcheck disable=SC2034
(
    WORK_DIR="$RB_WORK"
    TARGET_MOD="$RB_MOD"
    SAVED_MODELS="$RB_WORK/saved_models"
    SAVED_CFG="$RB_WORK/SpireAdvisor.config.json"
    CLEANUP_HELPER="$TMP_ROOT/cleanup_helper.sh"
    sed -n '/^cleanup()/,/^}/p' "$INSTALLER" > "$CLEANUP_HELPER"
    # shellcheck source=/dev/null
    . "$CLEANUP_HELPER"
    cleanup
)
assert_exists "$RB_MOD/models/IRONCLAD-rb.pt"
assert_exists "$RB_MOD/SpireAdvisor.config.json"
assert_not_exists "$RB_WORK"

echo "[Test 10] Version mismatch double confirmation & empty expected version..."
VER_GAME="$TMP_ROOT/VerGame"
mkdir -p -- "$VER_GAME"
printf '{"version":"v0.115.0","commit":"newcommit"}' > "$VER_GAME/release_info.json"
CUSTOM_ZIP="$TMP_ROOT/SpireAdvisor-custom.zip"
cp -- "$ADV_ZIP" "$CUSTOM_ZIP"

# Unversioned zip should succeed without hardcoded v0.114.0 failure
sh "$INSTALLER" --gamedir "$VER_GAME" --modelsdir "$MODELS_DIR" --localadvisorzip "$CUSTOM_ZIP" --roles none --lang en --yes
assert_exists "$VER_GAME/mods/SpireAdvisor/SpireAdvisor.dll"
rm -rf -- "$VER_GAME/mods"

# Verify check_game_version interactive flow directly
VER_HELPER="$TMP_ROOT/ver_helper.sh"
sed -n '/^check_game_version()/,/^}/p' "$INSTALLER" > "$VER_HELPER"

# First choice empty (default 1) -> cancels (exit 0) without installing
# shellcheck disable=SC2034
OUT_C1=$(
    SKIP_VERSION_CHECK=0; YES=0; RELEASE_INFO="$VER_GAME/release_info.json"
    CALL_N=0
    msg() { echo "MSG:$1"; }
    read_prompt() { CALL_N=$((CALL_N + 1)); READ_INPUT=""; return 0; }
    # shellcheck source=/dev/null
    . "$VER_HELPER"
    check_game_version "v0.114.0"
    echo "SHOULD_NOT_REACH"
)
printf '%s\n' "$OUT_C1" | grep -q "MSG:version_mismatch_title"
printf '%s\n' "$OUT_C1" | grep -q "MSG:version_mismatch_cancelled"
if printf '%s\n' "$OUT_C1" | grep -q "MSG:version_mismatch_risk"; then
    echo "ASSERTION FAILED: risk prompt must not appear when first prompt cancelled" >&2
    exit 1
fi
if printf '%s\n' "$OUT_C1" | grep -q "SHOULD_NOT_REACH"; then
    echo "ASSERTION FAILED: must exit on first cancel" >&2
    exit 1
fi

# First choice 2, second choice 1 -> cancels (exit 0) after risk warning
# shellcheck disable=SC2034
OUT_C2=$(
    SKIP_VERSION_CHECK=0; YES=0; RELEASE_INFO="$VER_GAME/release_info.json"
    CALL_N=0
    msg() { echo "MSG:$1"; }
    read_prompt() {
        CALL_N=$((CALL_N + 1))
        if [ "$CALL_N" -eq 1 ]; then READ_INPUT="2"; else READ_INPUT="1"; fi
        return 0
    }
    # shellcheck source=/dev/null
    . "$VER_HELPER"
    check_game_version "v0.114.0"
    echo "SHOULD_NOT_REACH"
)
printf '%s\n' "$OUT_C2" | grep -q "MSG:version_mismatch_risk"
printf '%s\n' "$OUT_C2" | grep -q "MSG:version_mismatch_cancelled"
if printf '%s\n' "$OUT_C2" | grep -q "SHOULD_NOT_REACH"; then
    echo "ASSERTION FAILED: must exit on second cancel" >&2
    exit 1
fi

# First choice 2, second choice 2 -> proceeds
# shellcheck disable=SC2034
OUT_OK=$(
    SKIP_VERSION_CHECK=0; YES=0; RELEASE_INFO="$VER_GAME/release_info.json"
    CALL_N=0
    msg() { echo "MSG:$1"; }
    read_prompt() { READ_INPUT="2"; return 0; }
    # shellcheck source=/dev/null
    . "$VER_HELPER"
    check_game_version "v0.114.0"
    echo "PROCEEDED"
)
printf '%s\n' "$OUT_OK" | grep -q "MSG:version_mismatch_confirmed"
printf '%s\n' "$OUT_OK" | grep -q "PROCEEDED"

echo "[Test 11] find_sha256_in_release_json accepts quoted manifest lines and rejects suffix matches..."
SHA_HELPER="$TMP_ROOT/sha_helper.sh"
sed -n '/^find_sha256_in_release_json()/,/^}/p' "$INSTALLER" > "$SHA_HELPER"
SHA_JSON="$TMP_ROOT/sha_adv.json"
cat > "$SHA_JSON" << 'EOF'
{
  "tag_name": "v1.9.0",
  "assets": [
    {"name": "SpireAdvisor-v1.9.0-STS2-v0.115.0.zip", "browser_download_url": "https://github.com/YuuLuo/spire-advisor/releases/download/v1.9.0/SpireAdvisor-v1.9.0-STS2-v0.115.0.zip"},
    "535f0d13cb6ba81ae1c970c23f01cdf7ad34c0d748e78d99faf06423a000e9c9  SpireAdvisor-v1.9.0-STS2-v0.115.0.zip",
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  SpireAdvisor-v1.9.0-STS2-v0.115.0.zip.bak"
  ]
}
EOF
FOUND_SHA=$(
    # shellcheck source=/dev/null
    . "$SHA_HELPER"
    find_sha256_in_release_json "$SHA_JSON" "SpireAdvisor-v1.9.0-STS2-v0.115.0.zip"
)
if [ "$FOUND_SHA" != "535f0d13cb6ba81ae1c970c23f01cdf7ad34c0d748e78d99faf06423a000e9c9" ]; then
    echo "ASSERTION FAILED: expected quoted manifest SHA-256, got '$FOUND_SHA'" >&2
    exit 1
fi

echo "[Test 12] Local artifact auto-detection next to script..."
LOCAL_SCAN_DIR="$TMP_ROOT/LocalScan"
mkdir -p -- "$LOCAL_SCAN_DIR"
UNREL_SRC="$TMP_ROOT/unrel_src"
mkdir -p -- "$UNREL_SRC"
printf 'not-a-mod' > "$UNREL_SRC/readme.txt"
UNREL_ZIP="$LOCAL_SCAN_DIR/unrelated.zip"
if command -v zip >/dev/null 2>&1; then
    (cd "$UNREL_SRC" && zip -qr "$UNREL_ZIP" .)
else
    python3 - "$UNREL_SRC" "$UNREL_ZIP" <<'PY'
import pathlib, sys, zipfile
src = pathlib.Path(sys.argv[1])
with zipfile.ZipFile(sys.argv[2], "w") as zf:
    for p in src.rglob("*"):
        if p.is_file():
            zf.write(p, p.relative_to(src))
PY
fi
cp -- "$ADV_ZIP" "$LOCAL_SCAN_DIR/my mod.zip"
cp -- "$W_ZIP" "$LOCAL_SCAN_DIR/my_weights.zip"

SCAN_HELPER="$TMP_ROOT/scan_helper.sh"
sed -n '/^zip_artifact_kind()/,/^MANIFEST_JSON=/p' "$INSTALLER" | sed '$d' > "$SCAN_HELPER"
(
    msg() { echo "MSG:$1:${2:-}:${3:-}"; }
    read_prompt() { READ_INPUT="$MOCK_CHOICE"; return 0; }
    # shellcheck source=/dev/null
    . "$SCAN_HELPER"

    [ "$(zip_artifact_kind "$UNREL_ZIP")" = "other" ] || { echo "ASSERTION FAILED: unrelated.zip must be other" >&2; exit 1; }
    [ "$(zip_artifact_kind "$LOCAL_SCAN_DIR/my mod.zip")" = "mod" ] || { echo "ASSERTION FAILED: my mod.zip must be mod" >&2; exit 1; }
    [ "$(zip_artifact_kind "$LOCAL_SCAN_DIR/my_weights.zip")" = "weights" ] || { echo "ASSERTION FAILED: my_weights.zip must be weights" >&2; exit 1; }

    MOCK_CHOICE=""
    select_local_artifacts_interactive "$LOCAL_SCAN_DIR" 1 1 >/dev/null
    [ "$FOUND_MOD_LABEL" = "my mod.zip" ] || { echo "ASSERTION FAILED: expected 'my mod.zip', got '$FOUND_MOD_LABEL'" >&2; exit 1; }
    [ "$FOUND_WEIGHTS_LABEL" = "my_weights.zip" ] || { echo "ASSERTION FAILED: expected 'my_weights.zip', got '$FOUND_WEIGHTS_LABEL'" >&2; exit 1; }

    printf 'pt' > "$LOCAL_SCAN_DIR/IRONCLAD-local.pt"
    select_local_artifacts_interactive "$LOCAL_SCAN_DIR" 1 1 >/dev/null
    [ "$FOUND_WEIGHTS_PATH" = "$LOCAL_SCAN_DIR" ] || { echo "ASSERTION FAILED: loose .pt must return scan dir" >&2; exit 1; }

    MOCK_CHOICE="2"
    if select_local_artifacts_interactive "$LOCAL_SCAN_DIR" 1 1 >/dev/null; then
        echo "ASSERTION FAILED: option 2 must decline local files" >&2
        exit 1
    fi
)

echo "ALL SH SMOKE TESTS PASSED!"
