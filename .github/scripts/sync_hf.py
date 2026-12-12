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

from huggingface_hub import CommitOperationAdd, HfApi

GITHUB_REPO = "YuuLuo/spirenet"
HF_REPO = "Losmus/spirenet-sts2"
CHECKSUMS_FILE = Path(__file__).resolve().parents[2] / "checksums.json"


def load_manifest_checksums(repo: str, tag_name: str) -> dict[str, str]:
    """Load authoritative SHA-256 digests from the local checksums.json manifest."""
    if not CHECKSUMS_FILE.is_file():
        return {}
    try:
        data = json.loads(CHECKSUMS_FILE.read_text(encoding="utf-8"))
        assets = (
            data.get("repos", {})
            .get(repo, {})
            .get("releases", {})
            .get(tag_name, {})
            .get("assets", {})
        )
        return {
            name: str(info.get("sha256", "")).lower()
            for name, info in assets.items()
            if name.endswith(".pt") and info.get("sha256")
        }
    except Exception:
        return {}


def extract_asset_digest(asset: dict) -> str:
    """Extract normalized SHA-256 hex digest from a GitHub Release asset object."""
    digest = str(asset.get("digest") or "").strip().lower()
    if digest.startswith("sha256:"):
        digest = digest[7:]
    return digest if re.fullmatch(r"[0-9a-f]{64}", digest) else ""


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
    manifest_checksums = load_manifest_checksums(GITHUB_REPO, tag_name)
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
    operations: list[CommitOperationAdd] = []

    with tempfile.TemporaryDirectory() as tmpdir:
        for asset in pt_assets:
            name = asset["name"]
            expected = (
                manifest_checksums.get(name)
                or extract_asset_digest(asset)
                or checksums.get(name, "")
            )
            remote_hf_sha = hf_files.get(name, "")
            if name in hf_files and expected and remote_hf_sha == expected:
                print(f"[SKIP] {name} already up to date on {HF_REPO}.")
                continue

            dest = Path(tmpdir) / name
            print(f"[SYNC] Downloading {name} from {GITHUB_REPO} ({tag_name})...")
            download_file(asset["browser_download_url"], dest)

            actual = sha256_file(dest)
            if expected and actual != expected:
                raise RuntimeError(f"SHA-256 mismatch for {name}: expected {expected}, got {actual}")
            if name in hf_files and remote_hf_sha and actual == remote_hf_sha:
                print(f"[SKIP] {name} matches existing HF blob ({actual[:12]}...).")
                dest.unlink(missing_ok=True)
                continue

            operations.append(CommitOperationAdd(path_in_repo=name, path_or_fileobj=str(dest)))

        if operations:
            print(f"[UPLOAD] Creating atomic commit with {len(operations)} file(s) on {HF_REPO}...")
            api.create_commit(
                repo_id=HF_REPO,
                repo_type="model",
                operations=operations,
                commit_message=f"sync: {len(operations)} weight(s) from {GITHUB_REPO} {tag_name}",
            )

    print(f"Done. Synced {len(operations)} file(s) for {tag_name}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
