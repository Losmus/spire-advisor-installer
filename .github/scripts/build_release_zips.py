#!/usr/bin/env python3
"""Build localized Release zip bundles from single-source installer scripts and .github/release-assets."""

from __future__ import annotations

import argparse
import stat
import sys
import zipfile
from pathlib import Path


def _read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8-sig")


def _to_crlf_bytes(path: Path, *, bom: bool = False) -> bytes:
    normalized = _read_text(path).replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")
    raw = normalized.encode("utf-8")
    return (b"\xef\xbb\xbf" + raw) if bom else raw


def _to_lf_bytes(path: Path) -> bytes:
    normalized = _read_text(path).replace("\r\n", "\n").replace("\r", "\n")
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
    assets_root = repo_root / ".github" / "release-assets"
    install_ps1 = (repo_root / "install.ps1").read_bytes()
    install_sh = (repo_root / "install.sh").read_bytes()
    out_dir.mkdir(parents=True, exist_ok=True)

    bundles: list[tuple[str, str, list[tuple[str, bytes, bool]]]] = [
        (
            "SpireAdvisor-Installer-Windows-zh-CN.zip",
            "SpireAdvisor-Installer-Windows-简体中文.zip",
            [
                ("install.ps1", install_ps1, False),
                ("安装或更新.bat", _to_crlf_bytes(assets_root / "windows-zh" / "安装或更新.bat"), False),
                ("卸载.bat", _to_crlf_bytes(assets_root / "windows-zh" / "卸载.bat"), False),
                ("使用说明.txt", _to_crlf_bytes(assets_root / "windows-zh" / "使用说明.txt", bom=True), False),
            ],
        ),
        (
            "SpireAdvisor-Installer-Windows-English.zip",
            "SpireAdvisor-Installer-Windows-English.zip",
            [
                ("install.ps1", install_ps1, False),
                ("Install-or-Update.bat", _to_crlf_bytes(assets_root / "windows-en" / "Install-or-Update.bat"), False),
                ("Uninstall.bat", _to_crlf_bytes(assets_root / "windows-en" / "Uninstall.bat"), False),
                ("README.txt", _to_crlf_bytes(assets_root / "windows-en" / "README.txt"), False),
            ],
        ),
        (
            "SpireAdvisor-Installer-macOS-Linux-zh-CN.zip",
            "SpireAdvisor-Installer-macOS-Linux-简体中文.zip",
            [
                ("install.sh", install_sh, True),
                ("使用说明.txt", _to_lf_bytes(assets_root / "posix-zh" / "使用说明.txt"), False),
            ],
        ),
        (
            "SpireAdvisor-Installer-macOS-Linux-English.zip",
            "SpireAdvisor-Installer-macOS-Linux-English.zip",
            [
                ("install.sh", install_sh, True),
                ("README.txt", _to_lf_bytes(assets_root / "posix-en" / "README.txt"), False),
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
