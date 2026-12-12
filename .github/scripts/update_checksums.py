#!/usr/bin/env python3
"""Fetch upstream GitHub release metadata and update checksums.json."""
import hashlib
import json
import os
import re
import sys
import tempfile
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

REPOS = ["YuuLuo/spire-advisor", "YuuLuo/spirenet"]
ALLOWED_URL_RE = re.compile(r"^https://github\.com/(YuuLuo|Losmus)/")
ALLOWED_NAME_RE = re.compile(r"^[\w.-]+$")
MAX_RELEASES_PER_REPO = 5


def gh_headers() -> dict[str, str]:
    headers = {
        "User-Agent": "spire-advisor-installer-checksums",
        "Accept": "application/vnd.github+json",
    }
    token = os.environ.get("GITHUB_TOKEN", "").strip()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


def fetch_json(url: str) -> object:
    req = urllib.request.Request(url, headers=gh_headers())
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def parse_checksums_from_body(body: str) -> dict[str, str]:
    checksums: dict[str, str] = {}
    for line in (body or "").splitlines():
        m1 = re.search(r"([0-9a-fA-F]{64})\s+([^\s`|]+)", line)
        if m1:
            checksums[m1.group(2)] = m1.group(1).lower()
            continue
        m2 = re.search(r"([^\s`|]+\.(?:zip|pt))\s*[:|` ]+([0-9a-fA-F]{64})", line)
        if m2:
            checksums[m2.group(1)] = m2.group(2).lower()
    return checksums


def extract_asset_digest(asset: dict) -> str:
    """Extract normalized SHA-256 hex digest from a GitHub Release asset object."""
    digest = str(asset.get("digest") or "").strip().lower()
    if digest.startswith("sha256:"):
        digest = digest[7:]
    return digest if re.fullmatch(r"[0-9a-f]{64}", digest) else ""


def compute_remote_sha256(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "spire-advisor-installer-checksums"})
    h = hashlib.sha256()
    with urllib.request.urlopen(req, timeout=300) as resp:
        while True:
            buf = resp.read(1024 * 1024)
            if not buf:
                break
            h.update(buf)
    return h.hexdigest().lower()


def build_repo_entry(repo: str, existing_repo: dict | None) -> dict:
    releases_url = f"https://api.github.com/repos/{repo}/releases?per_page={MAX_RELEASES_PER_REPO}"
    releases_raw = fetch_json(releases_url)
    if not isinstance(releases_raw, list) or not releases_raw:
        raise RuntimeError(f"No releases returned for {repo}")

    existing_releases = (existing_repo or {}).get("releases", {})
    latest_tag = ""
    releases_out: dict[str, dict] = {}

    for rel in releases_raw:
        if rel.get("draft") or rel.get("prerelease"):
            continue
        tag = str(rel.get("tag_name") or "").strip()
        if not tag:
            continue
        if not latest_tag:
            latest_tag = tag

        # Reuse cached hashes if tag already recorded with all assets
        assets_raw = rel.get("assets") or []
        if tag in existing_releases and existing_releases[tag].get("assets"):
            existing_assets = existing_releases[tag]["assets"]
            expected_names = {
                a.get("name", "")
                for a in assets_raw
                if ALLOWED_NAME_RE.match(a.get("name", ""))
                and (a.get("name", "").endswith(".zip") or a.get("name", "").endswith(".pt"))
            }
            if expected_names and expected_names.issubset(existing_assets.keys()):
                releases_out[tag] = existing_releases[tag]
                continue

        body_checksums = parse_checksums_from_body(rel.get("body") or "")
        assets_out: dict[str, dict[str, str]] = {}
        for asset in assets_raw:
            name = str(asset.get("name") or "").strip()
            url = str(asset.get("browser_download_url") or "").strip()
            if not name or not (name.endswith(".zip") or name.endswith(".pt")):
                continue
            if not ALLOWED_NAME_RE.match(name):
                print(f"[WARN] Skipping unsafe asset name in {repo}@{tag}: {name!r}", file=sys.stderr)
                continue
            if not ALLOWED_URL_RE.match(url):
                print(f"[WARN] Skipping untrusted asset URL in {repo}@{tag}: {url!r}", file=sys.stderr)
                continue

            sha = body_checksums.get(name) or extract_asset_digest(asset)
            if not sha:
                print(f"[INFO] Computing SHA-256 for {repo}@{tag}/{name} (not in release body or asset digest)...")
                sha = compute_remote_sha256(url)

            assets_out[name] = {
                "sha256": sha,
                "url": url,
            }

        if assets_out:
            releases_out[tag] = {"assets": assets_out}

    if not latest_tag or not releases_out:
        raise RuntimeError(f"No valid releases/assets found for {repo}")

    return {
        "latest": latest_tag,
        "releases": releases_out,
    }


def main() -> int:
    repo_root = Path(__file__).resolve().parents[2]
    out_path = repo_root / "checksums.json"

    existing_data: dict = {}
    if out_path.exists():
        try:
            existing_data = json.loads(out_path.read_text(encoding="utf-8"))
        except Exception:
            existing_data = {}

    existing_repos = existing_data.get("repos", {})
    new_repos: dict[str, dict] = {}
    for repo in REPOS:
        new_repos[repo] = build_repo_entry(repo, existing_repos.get(repo))

    if new_repos == existing_repos and out_path.exists():
        print("checksums.json is already up to date.")
        return 0

    payload = {
        "schema_version": 1,
        "generated_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "repos": new_repos,
    }
    out_path.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(f"Updated {out_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
