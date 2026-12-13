SpireAdvisor & SpireNet Installer (Windows - English)
========================================================

1. Quick Start
- Extract the ENTIRE zip archive to a normal folder first (do not run from inside the zip viewer).
- Double-click "Install-or-Update.bat" to detect Slay the Spire 2, verify versions, and install/update the Mod and weights.
- To uninstall, double-click "Uninstall.bat".

2. Included Files
- Install-or-Update.bat : Runs local install.ps1 in English mode (-lang en)
- Uninstall.bat         : Runs local install.ps1 -lang en -uninstall
- install.ps1           : Core installer script (keep it next to the .bat files)
- README.txt            : This guide

3. FAQ
- Game version mismatch:
  When the game updates, please check the original author's update announcements for a compatible Mod release.
  Interactive mode requires a double confirmation with a risk warning before installing an older version.
- Game directory not found:
  Paste or drag the Slay the Spire 2 folder (containing release_info.json) when prompted.
- File locked / cannot replace DLL:
  Fully close Slay the Spire 2 and any background Python processes, then retry.
- Using already-downloaded local files:
  Place the original Mod archive (.zip) and/or model weights (.pt files or weights .zip) next to "Install-or-Update.bat" and run it. The installer will detect them and ask whether to install locally (skips cloud signature & SHA-256 verification) or download remotely.

4. Advanced PowerShell Usage (run from the extracted folder)
- Specific roles only:   .\install.ps1 -lang en -roles ironclad,silent
- Uninstall (keep data): .\install.ps1 -lang en -uninstall
- Uninstall + purge:     .\install.ps1 -lang en -uninstall -purgedata
- Custom game path:      .\install.ps1 -lang en -gamedir "G:\SteamLibrary\steamapps\common\Slay the Spire 2"

Repository: https://github.com/Losmus/spire-advisor-installer
