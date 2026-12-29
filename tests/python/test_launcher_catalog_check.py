"""The release check that launcher.json lists every installer with a checksum."""

from __future__ import annotations

import copy
import hashlib
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ci"))
import check_launcher_catalog as cat  # noqa: E402

VERSION = "1.2.3"


def _make(tmp_path: Path) -> dict:
    downloads = []
    for platform, arch, name in cat.expected_installers(VERSION):
        data = name.encode()
        (tmp_path / name).write_bytes(data)
        downloads.append({
            "platform": platform, "arch": arch, "filename": name, "format": cat.package_format(name),
            "download_url": f"https://cdn.blazium.online/launcher/{VERSION}/{name}",
            "sha256": hashlib.sha256(data).hexdigest(), "size": len(data),
        })
    return {"latest": VERSION, "versions": {VERSION: {"released_on": "2026-01-01T00:00:00Z", "downloads": downloads}}}


def test_a_complete_catalog_passes(tmp_path: Path) -> None:
    assert cat.check(_make(tmp_path), VERSION, tmp_path) == []


def test_a_missing_installer_is_named(tmp_path: Path) -> None:
    doc = _make(tmp_path)
    doc["versions"][VERSION]["downloads"].pop()
    assert any("linux/x86_64: no download listed" in p for p in cat.check(doc, VERSION, tmp_path))


def test_a_missing_or_bad_checksum_is_named(tmp_path: Path) -> None:
    doc = _make(tmp_path)
    del doc["versions"][VERSION]["downloads"][0]["sha256"]
    assert any("sha256 is missing" in p for p in cat.check(doc, VERSION, tmp_path))
    doc = _make(tmp_path)
    doc["versions"][VERSION]["downloads"][1]["sha256"] = "0" * 64
    assert any("does not match" in p for p in cat.check(doc, VERSION, tmp_path))


def test_the_wrong_latest_and_a_wrong_name_are_named(tmp_path: Path) -> None:
    doc = _make(tmp_path)
    doc["latest"] = "9.9.9"
    assert any("latest is" in p for p in cat.check(doc, VERSION, tmp_path))
    doc = copy.deepcopy(_make(tmp_path))
    doc["versions"][VERSION]["downloads"][0]["filename"] = "other.exe"
    problems = cat.check(doc, VERSION, tmp_path)
    assert any("no download listed" in p and "BlaziumLauncher-Setup-1.2.3.exe" in p for p in problems)


def test_the_appimage_cannot_replace_the_deb_as_the_first_linux_download(tmp_path: Path) -> None:
    doc = _make(tmp_path)
    downloads = doc["versions"][VERSION]["downloads"]
    downloads[1], downloads[2] = downloads[2], downloads[1]
    assert any("first download" in p and ".deb" in p for p in cat.check(doc, VERSION, tmp_path))


def test_duplicate_portable_download_is_rejected(tmp_path: Path) -> None:
    doc = _make(tmp_path)
    rows = doc["versions"][VERSION]["downloads"]
    rows.append(dict(rows[-1]))
    assert any("duplicate download" in p for p in cat.check(doc, VERSION, tmp_path))


def test_the_command_line_fails_on_a_bad_catalog(tmp_path: Path) -> None:
    doc = _make(tmp_path)
    (tmp_path / "launcher.json").write_text(json.dumps(doc), encoding="utf-8")
    good = subprocess.run([sys.executable, str(ROOT / "ci" / "check_launcher_catalog.py"), "--catalog", str(tmp_path / "launcher.json"), "--version", VERSION, "--dist", str(tmp_path)], capture_output=True, text=True)
    assert good.returncode == 0, good.stderr
    del doc["versions"][VERSION]["downloads"][0]["sha256"]
    (tmp_path / "launcher.json").write_text(json.dumps(doc), encoding="utf-8")
    bad = subprocess.run([sys.executable, str(ROOT / "ci" / "check_launcher_catalog.py"), "--catalog", str(tmp_path / "launcher.json"), "--version", VERSION], capture_output=True, text=True)
    assert bad.returncode == 1 and "sha256" in bad.stderr


def test_the_release_job_runs_the_check() -> None:
    workflow = (ROOT / ".github" / "workflows" / "cicd.yml").read_text(encoding="utf-8")
    assert workflow.count("ci/check_launcher_catalog.py") >= 2
