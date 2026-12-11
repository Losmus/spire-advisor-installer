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
- Custom game path:    sh install.sh --lang en --game-dir "/path/to/Slay the Spire 2"
- Uninstall + purge:   sh install.sh --lang en --uninstall --purge-data

3. FAQ
- On game version mismatch, please check the original author's update announcements.
  Interactive mode requires a double confirmation before installing an older version.
- Downloads verify the signed manifest and SHA-256 with automatic mirror failover and resume.

Repository: https://github.com/Losmus/spire-advisor-installer
