#!/usr/bin/env python3
"""Check a launcher.json before it is published: every installer is listed with a real checksum.

The launcher's update check refuses an entry with no checksum, so a catalog that lacks one would
silently stop every player's updates. This runs in the release job after launcher.json is written
and again against the CDN copy, and fails the release instead.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

HEX64 = re.compile(r"^[0-9a-f]{64}$")


def expected_installers(version: str) -> dict[tuple[str, str], str]:
    return {
        ("windows", "x86_64"): f"BlaziumLauncher-Setup-{version}.exe",
        ("linux", "x86_64"): f"blazium-games_{version}_amd64.deb",
    }


def check(doc: dict[str, Any], version: str, dist: Path | None = None) -> list[str]:
    """Return every problem found; an empty list means the catalog is fit to publish."""
    problems: list[str] = []
    if str(doc.get("latest", "")) != version:
        problems.append(f"latest is {doc.get('latest')!r}, expected {version!r}")
    versions = doc.get("versions")
    entry = versions.get(version) if isinstance(versions, dict) else None
    if not isinstance(entry, dict):
        return problems + [f"no versions[{version!r}] entry"]
    downloads = entry.get("downloads")
    if not isinstance(downloads, list) or not downloads:
        return problems + ["the version lists no downloads"]
    seen: dict[tuple[str, str], dict[str, Any]] = {}
    for item in downloads:
        if isinstance(item, dict):
            seen[(str(item.get("platform", "")), str(item.get("arch", "")))] = item
    for key, filename in expected_installers(version).items():
        label = "/".join(key)
        item = seen.get(key)
        if item is None:
            problems.append(f"{label}: no download listed")
            continue
        if item.get("filename") != filename:
            problems.append(f"{label}: filename is {item.get('filename')!r}, expected {filename!r}")
        digest = str(item.get("sha256", "")).strip().lower()
        if not HEX64.match(digest):
            problems.append(f"{label}: sha256 is missing or not 64 hex digits")
        if not isinstance(item.get("size"), int) or item["size"] <= 0:
            problems.append(f"{label}: size is missing")
        url = str(item.get("download_url", ""))
        if not url.startswith("https://") or not url.endswith("/" + filename):
            problems.append(f"{label}: download_url does not end in the installer name")
        if dist is not None:
            path = dist / filename
            if not path.is_file():
                problems.append(f"{label}: {filename} is not in {dist}")
            else:
                data = path.read_bytes()
                if HEX64.match(digest) and hashlib.sha256(data).hexdigest() != digest:
                    problems.append(f"{label}: sha256 does not match {filename}")
                if isinstance(item.get("size"), int) and item["size"] != len(data):
                    problems.append(f"{label}: size does not match {filename}")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--dist", help="Folder holding the installers, to compare checksums with")
    args = parser.parse_args()
    doc = json.loads(Path(args.catalog).read_text(encoding="utf-8"))
    problems = check(doc, args.version, Path(args.dist) if args.dist else None)
    for line in problems:
        print(f"launcher.json: {line}", file=sys.stderr)
    if problems:
        return 1
    print(f"launcher.json for {args.version} lists every installer with a checksum")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
