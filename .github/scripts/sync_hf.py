#!/usr/bin/env python3
"""Sync latest .pt weights from YuuLuo/spirenet GitHub Releases to Hugging Face."""
import hashlib
import json
import os
import re
import sys
import tempfile
import urllib.request
from pathlib import Path

from huggingface_hub import HfApi

GITHUB_REPO = "YuuLuo/spirenet"
HF_REPO = "Losmus/spirenet-sts2"


def fetch_json(url: str, headers: dict[str, str] | None = None) -> dict:
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def parse_checksums(body: str) -> dict[str, str]:
    checksums: dict[str, str] = {}
    for line in (body or "").splitlines():
        m1 = re.search(r"([0-9a-fA-F]{64})\s+([^\s`|]+\.pt)", line)
        if m1:
            checksums[m1.group(2)] = m1.group(1).lower()
            continue
        m2 = re.search(r"([^\s`|]+\.pt).*?([0-9a-fA-F]{64})", line)
        if m2:
            checksums[m2.group(1)] = m2.group(2).lower()
    return checksums


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest().lower()


def download_file(url: str, dest: Path) -> None:
    req = urllib.request.Request(url, headers={"User-Agent": "spire-advisor-installer-sync"})
    with urllib.request.urlopen(req, timeout=300) as resp, dest.open("wb") as out:
        while True:
            buf = resp.read(1024 * 1024)
            if not buf:
                break
            out.write(buf)


def main() -> int:
    hf_token = os.environ.get("HF_TOKEN", "").strip()
    if not hf_token:
        print("Error: HF_TOKEN secret is not set.", file=sys.stderr)
        return 1

    tag = os.environ.get("RELEASE_TAG", "latest").strip() or "latest"
    api_url = (
        f"https://api.github.com/repos/{GITHUB_REPO}/releases/latest"
        if tag == "latest"
        else f"https://api.github.com/repos/{GITHUB_REPO}/releases/tags/{tag}"
    )
    gh_headers = {
        "User-Agent": "spire-advisor-installer-sync",
        "Accept": "application/vnd.github+json",
    }
    gh_token = os.environ.get("GITHUB_TOKEN", "").strip()
    if gh_token:
        gh_headers["Authorization"] = f"Bearer {gh_token}"

    release = fetch_json(api_url, gh_headers)
    tag_name = release["tag_name"]
    checksums = parse_checksums(release.get("body", ""))
    pt_assets = [a for a in release.get("assets", []) if a["name"].endswith(".pt")]
    if not pt_assets:
        print(f"No .pt assets found in {GITHUB_REPO} ({tag_name}).")
        return 0

    hf_info = fetch_json(f"https://huggingface.co/api/models/{HF_REPO}?blobs=true")
    hf_files = {
        s["rfilename"]: (s.get("lfs") or {}).get("sha256", "").lower()
        for s in hf_info.get("siblings", [])
        if s["rfilename"].endswith(".pt")
    }

    api = HfApi(token=hf_token)
    synced = 0

    with tempfile.TemporaryDirectory() as tmpdir:
        for asset in pt_assets:
            name = asset["name"]
            expected = checksums.get(name, "")
            remote_hf_sha = hf_files.get(name, "")
            if name in hf_files and (not expected or remote_hf_sha == expected):
                print(f"[SKIP] {name} already up to date on {HF_REPO}.")
                continue

            dest = Path(tmpdir) / name
            print(f"[SYNC] Downloading {name} from {GITHUB_REPO} ({tag_name})...")
            download_file(asset["browser_download_url"], dest)

            actual = sha256_file(dest)
            if expected and actual != expected:
                raise RuntimeError(f"SHA-256 mismatch for {name}: expected {expected}, got {actual}")

            print(f"[UPLOAD] Uploading {name} to {HF_REPO}...")
            api.upload_file(
                path_or_fileobj=str(dest),
                path_in_repo=name,
                repo_id=HF_REPO,
                repo_type="model",
                commit_message=f"sync: {name} from {GITHUB_REPO} {tag_name}",
            )
            dest.unlink(missing_ok=True)
            synced += 1

    print(f"Done. Synced {synced} file(s) for {tag_name}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
