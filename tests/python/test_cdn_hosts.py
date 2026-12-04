"""Which CDN each download comes from.

The games platform (the launcher, its catalog and installer, and chauffeur) is on
cdn.blazium.online. The engine tools (BlaziumHub, blazium-cli, crash_reporter) are on
cdn.blazium.app. These tests fail if a launcher URL drifts onto the engine CDN or the
other way round.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ci"))

import catalog_integrity  # noqa: E402
from catalog_integrity import pinned_url  # noqa: E402

GAMES_CDN = "cdn.blazium.online"
ENGINE_CDN = "cdn.blazium.app"


def _read(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def test_both_blazium_cdns_are_allowed_and_nothing_else():
    assert catalog_integrity.ALLOWED_HOSTS == frozenset({GAMES_CDN, ENGINE_CDN})


def test_games_cdn_downloads_pass_the_pin():
    assert pinned_url(f"https://{GAMES_CDN}/launcher/0.2.5/BlaziumLauncher-Setup-0.2.5.exe")
    assert pinned_url(f"https://{GAMES_CDN}/tools/chauffeur/windows-amd64/0.1.19/archive/default")


def test_engine_cdn_downloads_still_pass_the_pin():
    assert pinned_url(f"https://{ENGINE_CDN}/cli/windows/x86_64/1.2.3/blazium-cli.exe")
    assert pinned_url(f"https://{ENGINE_CDN}/hub/windows/1.2.3/setup.exe")


def test_lookalike_and_plain_http_hosts_are_rejected():
    assert not pinned_url(f"https://{GAMES_CDN}.evil.example/launcher/setup.exe")
    assert not pinned_url(f"https://evil.example/{GAMES_CDN}/launcher/setup.exe")
    assert not pinned_url(f"http://{GAMES_CDN}/launcher/setup.exe")
    assert not pinned_url(f"https://user:pass@{GAMES_CDN}/launcher/setup.exe")
    assert not pinned_url(f"https://{GAMES_CDN}:8443/launcher/setup.exe")


def test_chauffeur_is_fetched_from_the_games_cdn():
    fetch = _read("ci/fetch_chauffeur.py")
    assert re.search(r'URL_TEMPLATE\s*=\s*"https://cdn\.blazium\.online/', fetch)
    pins = _read("packaging/chauffeur/pins.json")
    assert f"https://{GAMES_CDN}/tools/chauffeur/" in pins
    assert f"https://{ENGINE_CDN}/" not in pins


def test_engine_tool_fetchers_stay_on_the_engine_cdn():
    # blazium-cli and crash_reporter are engine tools, so their catalogs stay on cdn.blazium.app.
    for rel in ("ci/fetch_latest_cli.py", "ci/fetch_latest_crash_reporter.py"):
        src = _read(rel)
        assert f"https://{ENGINE_CDN}/" in src, rel
        assert f"https://{GAMES_CDN}/" not in src, rel


def test_hub_installer_stays_on_the_engine_cdn():
    script = _read("packaging/windows/select_hub.ps1")
    assert '$PinnedHost = "cdn.blazium.app"' in script
    assert "cdn.blazium.online" not in script


def test_release_publishes_the_launcher_to_the_games_cdn_last():
    yaml = pytest.importorskip("yaml")
    wf = yaml.safe_load(_read(".github/workflows/cicd.yml"))
    release = wf["jobs"]["release"]
    # The Spaces keys are production secrets, so the release job waits for the production approval.
    assert release["environment"] == "production"
    step = next(s for s in release["steps"] if s.get("name") == "Publish to the games CDN")
    script = step["run"]
    # Installers upload before the catalog, so a player never reads a catalog with missing files.
    assert script.index('launcher/${VERSION}/${name}') < script.index("launcher/launcher.json")
    assert "--acl public-read" in script
    assert '--cache-control "no-cache"' in script
    # The copy on the CDN points at the CDN. The GitHub release keeps its own catalog.
    assert "https://cdn.blazium.online/launcher/" in script
    assert "releases/download/" in _read(".github/workflows/cicd.yml")
