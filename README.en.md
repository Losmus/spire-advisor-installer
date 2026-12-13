# SpireAdvisor Installer

[中文](README.md) | **English**

One-click CLI installer, updater, and uninstaller for [YuuLuo/spire-advisor](https://github.com/YuuLuo/spire-advisor) (in-game AI tactical advisor & watchable auto-play mod for *Slay the Spire 2*) and its companion weights [YuuLuo/spirenet](https://github.com/YuuLuo/spirenet).

No need to clone this repository or upstream sources — it fetches official prebuilt Release assets directly and verifies SHA-256 checksums.

## Features

- **Zero dependencies**: Windows uses built-in PowerShell 5.1; macOS / Linux uses POSIX `sh` + `curl`.
- **Automatic game detection**: Windows reads the Steam registry and parses `libraryfolders.vdf` across all Steam libraries; macOS / Linux (including Flatpak / Steam Deck) also parses `libraryfolders.vdf`.
- **Strict game version check**: Verifies `release_info.json` (e.g. `v0.115.0`) before installing to prevent version-mismatch crashes.
- **RSA-signed manifest & mirror failover**: Verifies `checksums.json` / `checksums.json.sig` with an embedded RSA-2048 public key before checking every asset's SHA-256. Orders Hugging Face vs. `hf-mirror.com` automatically by locale/timezone, supports resumable downloads, and falls back to GitHub Releases + built-in mirrors (`gh-proxy.com` / `v4.gh-proxy.org` / `ghfast.top` / `ghproxy.net`).
- **Role-selective weights**: Install the all-in-one 6-role pack (`all`) or only specific characters (e.g. `ironclad,silent`) to save bandwidth; automatically prunes outdated per-role `.pt` files and stale cached archives on upgrade.
- **Smart integrity check & non-destructive updates**: Checks local mod core files, version, and weights SHA-256. Guards against running-game / locked DLL writes and performs atomic directory swaps to preserve `SpireAdvisor.config.json`. When already up to date, provides a `1-5` interactive menu (keep / force repair / move models dir / uninstall models only / uninstall SpireAdvisor) and lets you choose the models directory (user dir / game mod dir / custom dir).
- **Local offline bundle auto-detection**: In interactive mode, scans the directory next to the script for `.zip` archives (peeked by internal entries to distinguish Mod vs. weights packs) and `.pt` files, prompting to install locally (skip download) or download remotely.
- **Automatic bilingual UI**: Automatically displays Chinese or English prompts based on OS locale (or override with `-lang zh|en`).
- **All-lowercase CLI options**: Every parameter name is lowercase for effortless typing.

---

## Quick Start

### Recommended: Download a Release Zip (Best for desktop users & mobile sharing)

Go to [GitHub Releases](https://github.com/Losmus/spire-advisor-installer/releases) and download the bundle matching your language, then **extract the entire archive**:

- **Windows (English)**: `SpireAdvisor-Installer-Windows-English.zip` (includes `Install-or-Update.bat`, `Uninstall.bat`, `install.ps1`, `README.txt`)
- **Windows (简体中文)**: `SpireAdvisor-Installer-Windows-简体中文.zip`
- **macOS / Linux (English)**: `SpireAdvisor-Installer-macOS-Linux-English.zip`
- **macOS / Linux (简体中文)**: `SpireAdvisor-Installer-macOS-Linux-简体中文.zip`

After extracting on Windows, double-click `Install-or-Update.bat` — no separate script download required.

### Windows (`install.bat` or PowerShell)

**Double-click `install.bat`**: Runs local `install.ps1` if present next to it; otherwise fetches `install.ps1` only from the official GitHub raw URL (no untrusted third-party proxy execution, and no unconditional UAC elevation).

**One-line install (auto-detects game directory and installs all 6 character weights):**

```powershell
irm https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1 | iex
```

**Common options (when running locally):**

```powershell
# Install only Ironclad and Silent weights
.\install.ps1 -roles ironclad,silent

# Use a custom GitHub download mirror prefix (auto-failover is used when omitted)
.\install.ps1 -mirror "https://gh-proxy.com/"

# Specify game directory manually
.\install.ps1 -gamedir "G:\SteamLibrary\steamapps\common\Slay the Spire 2"

# Offline install from locally downloaded archives (or place original .zip / .pt files next to the script to be prompted automatically)
.\install.ps1 -localadvisorzip ".\SpireAdvisor-v1.9.0-STS2-v0.115.0.zip" -localweightspath ".\STS2-v0.114.0-A10-six-roles-1207ctrl-20261203.zip"

# Uninstall mod (keeps weights & config; add -purgedata to also remove %LOCALAPPDATA%\SpireAdvisor)
.\install.ps1 -uninstall
```

### macOS / Linux

```sh
curl -fsSL https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.sh | sh
```

Common options (same names as `install.ps1`, with `--` prefix): `--gamedir`, `--roles ironclad,silent`, `--mirror <prefix>`, `--localadvisorzip`, `--localweightspath`, `--uninstall`, `--purgedata`.

---

## Options (`-option` for `install.ps1`, `--option` for `install.sh`)

| Option | Default | Description |
|---|---|---|
| `-gamedir` | Auto-detect | Explicit path to *Slay the Spire 2* install directory |
| `-modelsdir` | `%LOCALAPPDATA%\SpireAdvisor\models` | Target directory for `.pt` model weights |
| `-roles` | `all` | `all`, `none` (skip weights), or comma-separated: `ironclad,silent,defect,regent,necrobinder,fool` |
| `-advisortag` | `latest` | `spire-advisor` Release tag (e.g. `v1.9.0`) |
| `-weightstag` | `latest` | `spirenet` Release tag (e.g. `v2.2`) |
| `-mirror` | Auto-failover | Custom GitHub mirror prefix (auto-tries built-in mirrors when empty) |
| `-localadvisorzip` | Empty | Local SpireAdvisor release zip for offline install |
| `-localweightspath` | Empty | Local weights zip, `.pt` file, or folder for offline install |
| `-lang` | Auto-detect | Prompt language (`zh` or `en`) |
| `-force` | `$false` | Force reinstall / redownload even if already up to date |
| `-skipversioncheck` | `$false` | Skip `release_info.json` version verification |
| `-uninstall` | `$false` | Uninstall `mods\SpireAdvisor` |
| `-purgedata` | `$false` | With `-uninstall`, also remove `%LOCALAPPDATA%\SpireAdvisor` |
| `-yes` | `$false` | Non-interactive mode (fail instead of prompting if auto-detect fails) |

---

## Local Testing

Run the offline smoke tests (simulates fresh install, config/model preservation, version mismatch rejection, and uninstall in a temp folder with no network calls):

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\test_install.ps1
```

macOS / Linux offline smoke tests:

```sh
sh ./tests/test_install.sh
```
