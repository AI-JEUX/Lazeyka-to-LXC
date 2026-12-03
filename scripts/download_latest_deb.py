#!/usr/bin/env python3
"""Fetch and verify the official LAZEYKA amd64 .deb from the latest GitHub release."""
import hashlib
import json
import re
import sys
import urllib.request
from pathlib import Path

API_URL = "https://api.github.com/repos/reb0oornalexey/LAZEYKA/releases/latest"
DOWNLOAD_PREFIX = "https://github.com/reb0oornalexey/LAZEYKA/releases/download/"
MAX_BYTES = 512 * 1024 * 1024


def get(url: str, timeout: int = 30):
    request = urllib.request.Request(
        url,
        headers={"Accept": "application/vnd.github+json", "User-Agent": "LAZEYKA-LXC-Installer"},
    )
    return urllib.request.urlopen(request, timeout=timeout)


def checked_url(asset: dict) -> str:
    url = str(asset.get("browser_download_url", ""))
    if not url.startswith(DOWNLOAD_PREFIX):
        raise RuntimeError(f"Rejecting unexpected GitHub asset URL: {url}")
    return url


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} OUTPUT.deb", file=sys.stderr)
        return 2
    output = Path(sys.argv[1])
    with get(API_URL) as response:
        release = json.load(response)
    assets = {str(asset.get("name")): asset for asset in release.get("assets", [])}
    deb = assets.get("LAZEYKA_amd64.deb")
    checksum = assets.get("LAZEYKA_amd64.deb.sha256")
    if not deb or not checksum:
        raise RuntimeError("Latest release does not contain the amd64 .deb and SHA-256 file.")

    with get(checked_url(checksum)) as response:
        checksum_text = response.read(4096).decode("ascii", errors="replace")
    match = re.search(r"\b([a-fA-F0-9]{64})\b", checksum_text)
    if not match:
        raise RuntimeError("Could not parse the release SHA-256 file.")
    expected = match.group(1).lower()
    api_digest = str(deb.get("digest") or "")
    if api_digest.startswith("sha256:") and api_digest[7:].lower() != expected:
        raise RuntimeError("GitHub release digest does not match the published checksum file.")

    output.parent.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256()
    total = 0
    with get(checked_url(deb), timeout=90) as response, output.open("wb") as target:
        while True:
            block = response.read(1024 * 1024)
            if not block:
                break
            total += len(block)
            if total > MAX_BYTES:
                raise RuntimeError("Release package exceeds the 512 MiB safety limit.")
            target.write(block)
            digest.update(block)
    actual = digest.hexdigest()
    if actual != expected:
        output.unlink(missing_ok=True)
        raise RuntimeError("SHA-256 verification failed; package was deleted.")
    if api_digest.startswith("sha256:") and actual != api_digest[7:].lower():
        output.unlink(missing_ok=True)
        raise RuntimeError("Downloaded file does not match the GitHub asset digest.")

    print(f"Verified LAZEYKA {release.get('tag_name', 'latest')} ({total} bytes, SHA-256 OK)")
    print(output)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"Download failed: {exc}", file=sys.stderr)
        raise SystemExit(1)
