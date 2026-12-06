# SpireAdvisor Installer

[中文](README.md) | **English**

One-click CLI installer, updater, and uninstaller for [YuuLuo/spire-advisor](https://github.com/YuuLuo/spire-advisor) (in-game AI tactical advisor & watchable auto-play mod for *Slay the Spire 2*) and its companion weights [YuuLuo/spirenet](https://github.com/YuuLuo/spirenet).

No need to clone this repository or upstream sources — it fetches official prebuilt Release assets directly and verifies SHA-256 checksums.

## Features

- **Zero dependencies**: Windows uses built-in PowerShell 5.1; macOS / Linux uses POSIX `sh` + `curl`.
- **Automatic game detection**: Windows reads the Steam registry and parses `libraryfolders.vdf` across all Steam libraries; macOS / Linux checks standard Steam paths.
- **Strict game version check**: Verifies `release_info.json` (e.g. `v0.114.0`) before installing to prevent version-mismatch crashes.
- **Resumable downloads & SHA-256 verification**: Uses `curl -C -` for resumable downloads and extracts SHA-256 checksums from Release notes; supports an optional `-Mirror` prefix without sacrificing checksum verification.
- **Role-selective weights**: Install the all-in-one 6-role pack (`all`) or only specific characters (e.g. `ironclad,silent`) to save bandwidth.
- **Smart integrity check & non-destructive updates**: Checks local mod core files, version, and weights SHA-256. Repairs broken installs or upgrades outdated versions automatically; when already up to date, shows a simple `1/2/3` menu (keep / force repair / uninstall) for non-technical players, while preserving `SpireAdvisor.config.json`, mod-local `models/`, and other mods.
- **Automatic bilingual UI**: Automatically displays Chinese or English prompts based on OS locale (or override with `-Lang zh|en`).

---

## Quick Start

### Windows (PowerShell)

**One-line install (auto-detects game directory and installs all 6 character weights):**

```powershell
irm https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1 | iex
```

**Common options (when running locally):**

```powershell
# Install only Ironclad and Silent weights
.\install.ps1 -Roles ironclad,silent

# Use a GitHub download mirror prefix (official SHA-256 is still verified)
.\install.ps1 -Mirror "https://gh-proxy.com/"

# Specify game directory manually
.\install.ps1 -GameDir "G:\SteamLibrary\steamapps\common\Slay the Spire 2"

# Offline install from locally downloaded archives
.\install.ps1 -LocalAdvisorZip ".\SpireAdvisor-v1.7.4-STS2-v0.114.0.zip" -LocalWeightsPath ".\STS2-v0.114.0-A10-six-roles-1207ctrl-20261203.zip"

# Uninstall mod (keeps weights & config; add -PurgeData to also remove %LOCALAPPDATA%\SpireAdvisor)
.\install.ps1 -Uninstall
```

### macOS / Linux

```sh
curl -fsSL https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.sh | sh
```

Common options: `--game-dir`, `--roles ironclad,silent`, `--mirror <prefix>`, `--local-advisor-zip`, `--local-weights`, `--uninstall`, `--purge-data`.

---

## Options (`install.ps1`)

| Option | Default | Description |
|---|---|---|
| `-GameDir` | Auto-detect | Explicit path to *Slay the Spire 2* install directory |
| `-ModelsDir` | `%LOCALAPPDATA%\SpireAdvisor\models` | Target directory for `.pt` model weights |
| `-Roles` | `all` | `all`, `none` (skip weights), or comma-separated: `ironclad,silent,defect,regent,necrobinder,fool` |
| `-AdvisorTag` | `latest` | `spire-advisor` Release tag (e.g. `v1.7.4`) |
| `-WeightsTag` | `latest` | `spirenet` Release tag (e.g. `v2.2`) |
| `-Mirror` | Empty | Optional GitHub download mirror prefix (e.g. `https://gh-proxy.com/`) |
| `-LocalAdvisorZip` | Empty | Local SpireAdvisor release zip for offline install |
| `-LocalWeightsPath` | Empty | Local weights zip, `.pt` file, or folder for offline install |
| `-Lang` | Auto-detect | Prompt language (`zh` or `en`) |
| `-Force` | `$false` | Force reinstall / redownload even if already up to date |
| `-SkipVersionCheck` | `$false` | Skip `release_info.json` version verification |
| `-Uninstall` | `$false` | Uninstall `mods\SpireAdvisor` |
| `-PurgeData` | `$false` | With `-Uninstall`, also remove `%LOCALAPPDATA%\SpireAdvisor` |
| `-Yes` | `$false` | Non-interactive mode (fail instead of prompting if auto-detect fails) |

---

## Local Testing

Run the offline smoke tests (simulates fresh install, config/model preservation, version mismatch rejection, and uninstall in a temp folder with no network calls):

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\test_install.ps1
```
