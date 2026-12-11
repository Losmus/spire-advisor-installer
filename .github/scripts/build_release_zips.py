#!/usr/bin/env python3
"""Build localized Release zip bundles from the single-source installer scripts."""

from __future__ import annotations

import argparse
import stat
import sys
import zipfile
from pathlib import Path

WIN_ZH_INSTALL_BAT = """\
@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet 安装/更新工具
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet 安装或更新工具（简体中文）
echo ========================================================
echo.

if not exist "%~dp0install.ps1" (
    echo [ERROR] 未找到同目录下的 install.ps1，请先完整解压整个压缩包后再运行。
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -lang zh %*
set "EXIT_CODE=%errorlevel%"

echo.
echo ========================================================
if %EXIT_CODE% neq 0 (
    echo [ERROR] 执行退出（错误码 %EXIT_CODE%），请查看上方提示信息。
) else (
    echo [DONE] 操作已结束。
)
echo ========================================================
set "_SPIRE_FIRST_ARG=%~1"
if not defined _SPIRE_FIRST_ARG pause
exit /b %EXIT_CODE%
"""

WIN_ZH_UNINSTALL_BAT = """\
@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet 卸载工具
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet 卸载工具（简体中文）
echo ========================================================
echo.

if not exist "%~dp0install.ps1" (
    echo [ERROR] 未找到同目录下的 install.ps1，请先完整解压整个压缩包后再运行。
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -lang zh -uninstall %*
set "EXIT_CODE=%errorlevel%"

echo.
echo ========================================================
if %EXIT_CODE% neq 0 (
    echo [ERROR] 执行退出（错误码 %EXIT_CODE%），请查看上方提示信息。
) else (
    echo [DONE] 操作已结束。
)
echo ========================================================
set "_SPIRE_FIRST_ARG=%~1"
if not defined _SPIRE_FIRST_ARG pause
exit /b %EXIT_CODE%
"""

WIN_ZH_README = """\
SpireAdvisor & SpireNet 安装器（Windows 简体中文版）
========================================================

一、使用步骤
1. 请务必先将本压缩包【完整解压】到一个普通文件夹中（不要直接在压缩软件里双击运行）。
2. 双击「安装或更新.bat」即可自动检测《杀戮尖塔2》目录、校验版本并下载安装/更新 Mod 与模型权重。
3. 如需卸载，双击「卸载.bat」，按提示选择是否同时删除模型权重与配置。

二、文件说明
- 安装或更新.bat : 启动同目录 install.ps1（默认简体中文界面）
- 卸载.bat       : 调用 install.ps1 -uninstall 执行卸载
- install.ps1    : 核心安装脚本（请勿单独删除或移动）
- 使用说明.txt   : 本说明文件

三、常见问题（FAQ）
1. 提示“游戏版本与当前 Mod 不一致”
   - 游戏刚更新时，原作者可能尚未发布适配新版本的 Mod，请关注原作者更新公告。
   - 如确需尝试安装旧版本，交互模式下会进行两次确认并明确提示风险；不建议在未确认兼容时强行安装。
2. 提示无法找到《杀戮尖塔2》目录
   - 按提示直接输入或拖入游戏根目录（包含 release_info.json 的文件夹）。
3. 提示文件被占用 / 无法替换 DLL
   - 请先完全退出《杀戮尖塔2》及后台 Python 进程后重试。
4. 下载慢或失败
   - 安装脚本内置直连与多个镜像源自动回退，并会校验签名与 SHA-256，重新运行支持断点续传。

四、高级命令行用法（在解压目录打开 PowerShell）
- 仅安装指定角色权重：.\\install.ps1 -lang zh -roles ironclad,silent
- 仅卸载 Mod 保留模型：.\\install.ps1 -lang zh -uninstall
- 卸载并清理数据：     .\\install.ps1 -lang zh -uninstall -purgedata
- 手动指定游戏目录：   .\\install.ps1 -lang zh -gamedir "G:\\SteamLibrary\\steamapps\\common\\Slay the Spire 2"

项目地址：https://github.com/Losmus/spire-advisor-installer
"""

WIN_EN_INSTALL_BAT = """\
@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet Installer
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet Install / Update (English)
echo ========================================================
echo.

if not exist "%~dp0install.ps1" (
    echo [ERROR] install.ps1 not found next to this script. Please extract the entire zip first.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -lang en %*
set "EXIT_CODE=%errorlevel%"

echo.
echo ========================================================
if %EXIT_CODE% neq 0 (
    echo [ERROR] Installer exited with code %EXIT_CODE%. Please check the messages above.
) else (
    echo [DONE] Process finished.
)
echo ========================================================
set "_SPIRE_FIRST_ARG=%~1"
if not defined _SPIRE_FIRST_ARG pause
exit /b %EXIT_CODE%
"""

WIN_EN_UNINSTALL_BAT = """\
@echo off
setlocal EnableExtensions
chcp 65001 >nul 2>&1
title SpireAdvisor ^& SpireNet Uninstaller
cd /d "%~dp0"

echo ========================================================
echo   SpireAdvisor ^& SpireNet Uninstall (English)
echo ========================================================
echo.

if not exist "%~dp0install.ps1" (
    echo [ERROR] install.ps1 not found next to this script. Please extract the entire zip first.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -lang en -uninstall %*
set "EXIT_CODE=%errorlevel%"

echo.
echo ========================================================
if %EXIT_CODE% neq 0 (
    echo [ERROR] Uninstaller exited with code %EXIT_CODE%. Please check the messages above.
) else (
    echo [DONE] Process finished.
)
echo ========================================================
set "_SPIRE_FIRST_ARG=%~1"
if not defined _SPIRE_FIRST_ARG pause
exit /b %EXIT_CODE%
"""

WIN_EN_README = """\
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

4. Advanced PowerShell Usage (run from the extracted folder)
- Specific roles only:   .\\install.ps1 -lang en -roles ironclad,silent
- Uninstall (keep data): .\\install.ps1 -lang en -uninstall
- Uninstall + purge:     .\\install.ps1 -lang en -uninstall -purgedata
- Custom game path:      .\\install.ps1 -lang en -gamedir "G:\\SteamLibrary\\steamapps\\common\\Slay the Spire 2"

Repository: https://github.com/Losmus/spire-advisor-installer
"""

POSIX_ZH_README = """\
SpireAdvisor & SpireNet 安装器（macOS / Linux 简体中文版）
========================================================

一、使用步骤
1. 解压本压缩包后，在终端进入解压目录。
2. 安装或更新：
   sh install.sh --lang zh
3. 卸载（按提示选择是否同时删除模型权重与配置）：
   sh install.sh --lang zh --uninstall

二、常用参数
- 仅安装指定角色权重：sh install.sh --lang zh --roles ironclad,silent
- 手动指定游戏目录：  sh install.sh --lang zh --game-dir "/path/to/Slay the Spire 2"
- 卸载并清理数据：    sh install.sh --lang zh --uninstall --purge-data

三、常见问题
- 游戏版本不一致时，请关注原作者更新公告；交互模式下需两次确认才会安装旧版本。
- 下载失败或较慢时重新运行即可，脚本内置签名校验、SHA-256 校验与镜像回退/断点续传。

项目地址：https://github.com/Losmus/spire-advisor-installer
"""

POSIX_EN_README = """\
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
"""


def _to_crlf_bytes(text: str, *, bom: bool = False) -> bytes:
    normalized = text.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")
    raw = normalized.encode("utf-8")
    return (b"\xef\xbb\xbf" + raw) if bom else raw


def _to_lf_bytes(text: str) -> bytes:
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    return normalized.encode("utf-8")


def _write_entry(
    zf: zipfile.ZipFile,
    arcname: str,
    data: bytes,
    *,
    executable: bool = False,
) -> None:
    info = zipfile.ZipInfo(arcname)
    info.date_time = (2026, 12, 11, 0, 0, 0)
    info.compress_type = zipfile.ZIP_DEFLATED
    mode = 0o755 if executable else 0o644
    info.external_attr = (stat.S_IFREG | mode) << 16
    zf.writestr(info, data)


def build_all(repo_root: Path, out_dir: Path) -> list[tuple[Path, str]]:
    install_ps1 = (repo_root / "install.ps1").read_bytes()
    install_sh = (repo_root / "install.sh").read_bytes()
    out_dir.mkdir(parents=True, exist_ok=True)

    bundles: list[tuple[str, str, list[tuple[str, bytes, bool]]]] = [
        (
            "SpireAdvisor-Installer-Windows-zh-CN.zip",
            "SpireAdvisor-Installer-Windows-简体中文.zip",
            [
                ("install.ps1", install_ps1, False),
                ("安装或更新.bat", _to_crlf_bytes(WIN_ZH_INSTALL_BAT), False),
                ("卸载.bat", _to_crlf_bytes(WIN_ZH_UNINSTALL_BAT), False),
                ("使用说明.txt", _to_crlf_bytes(WIN_ZH_README, bom=True), False),
            ],
        ),
        (
            "SpireAdvisor-Installer-Windows-English.zip",
            "SpireAdvisor-Installer-Windows-English.zip",
            [
                ("install.ps1", install_ps1, False),
                ("Install-or-Update.bat", _to_crlf_bytes(WIN_EN_INSTALL_BAT), False),
                ("Uninstall.bat", _to_crlf_bytes(WIN_EN_UNINSTALL_BAT), False),
                ("README.txt", _to_crlf_bytes(WIN_EN_README), False),
            ],
        ),
        (
            "SpireAdvisor-Installer-macOS-Linux-zh-CN.zip",
            "SpireAdvisor-Installer-macOS-Linux-简体中文.zip",
            [
                ("install.sh", install_sh, True),
                ("使用说明.txt", _to_lf_bytes(POSIX_ZH_README), False),
            ],
        ),
        (
            "SpireAdvisor-Installer-macOS-Linux-English.zip",
            "SpireAdvisor-Installer-macOS-Linux-English.zip",
            [
                ("install.sh", install_sh, True),
                ("README.txt", _to_lf_bytes(POSIX_EN_README), False),
            ],
        ),
    ]

    results: list[tuple[Path, str]] = []
    for ascii_name, display_label, entries in bundles:
        zip_path = out_dir / ascii_name
        with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            for arcname, data, is_exec in entries:
                _write_entry(zf, arcname, data, executable=is_exec)
        results.append((zip_path, display_label))
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path(__file__).resolve().parents[2],
        help="Path to repository root",
    )
    parser.add_argument(
        "--out-dir",
        type=Path,
        required=True,
        help="Output directory for generated zip archives",
    )
    args = parser.parse_args()
    built = build_all(args.repo_root, args.out_dir)
    for path, label in built:
        print(f"{path.name}\t{label}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
