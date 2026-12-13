SpireAdvisor & SpireNet Installer (macOS / Linux - English)
========================================================

1. Quick Start
Extract the archive, open a terminal in the extracted folder, and run:
- Install / update:
  sh install.sh --lang en
- Uninstall:
  sh install.sh --lang en --uninstall

2. Common Options
- Specific roles only: sh install.sh --lang en --roles ironclad,silent
- Custom game path:    sh install.sh --lang en --gamedir "/path/to/Slay the Spire 2"
- Uninstall + purge:   sh install.sh --lang en --uninstall --purgedata

3. FAQ
- On game version mismatch, please check the original author's update announcements.
  Interactive mode requires a double confirmation before installing an older version.
- Downloads verify the signed manifest and SHA-256 with automatic mirror failover and resume.
- If you already downloaded the original Mod archive (.zip) and/or weights (.pt files or weights .zip), place them next to install.sh before running. The script will detect them and ask whether to install locally (skips cloud signature & SHA-256 verification) or download remotely.

Repository: https://github.com/Losmus/spire-advisor-installer
