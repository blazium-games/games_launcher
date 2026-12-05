#!/usr/bin/env python3
"""Run the launcher's GDScript tests on the pinned Blazium editor.

The launcher ships on the Blazium engine (a Godot fork), so the tests run on the same editor that
ci/templates.lock.json pins. The runner downloads the pinned editor from games_module with gh, checks
every file against the sha256 in the lock, and runs each test script headless.

BLAZIUM_EDITOR=<path> runs the tests on an editor you already have (it must match the lock to ship,
but the runner does not check it in that case).
"""

from __future__ import annotations

import hashlib
import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LOCK = ROOT / "ci" / "templates.lock.json"
PIN = ROOT / "ci" / "templates_pin.py"
REPO = "blazium-games/games_module"
PLATFORM_ASSETS = {
    "Windows": (
        "blazium.windows.editor.x86_64.exe",
        "blazium.windows.template_release.x86_64.exe",
        "blazium.windows.template_release.x86_64.blazium.exe",
    ),
    "Linux": (
        "blazium.linuxbsd.editor.x86_64",
        "blazium.linuxbsd.template_release.x86_64",
        "blazium.linuxbsd.template_release.x86_64.blazium",
    ),
}
SCRIPTS = [
    "res://tests/mod_install.gd",
    "res://tests/behavior.gd",
    "res://tests/login_page.gd",
    "res://tests/mod_launch_overwrite.gd",
    "res://tests/store_media.gd",
    "res://tests/player_mcp.gd",
    "res://tests/chat_persistence.gd",
    "res://tests/cli_tools.gd",
    "res://tests/local_bearer.gd",
    "res://tests/single_instance_port.gd",
]


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _pinned() -> tuple[str, list[str], dict[str, str]]:
    """Return (tag, editor-first asset names, sha256 by asset name) from the lock file."""
    system = platform.system()
    if system not in PLATFORM_ASSETS:
        raise SystemExit(f"no pinned Blazium editor for {system}")
    editor, template, alt = PLATFORM_ASSETS[system]
    plan = subprocess.run(
        [sys.executable, str(PIN), "plan", "--editor", editor, "--template", template, "--template-alt", alt],
        capture_output=True,
        text=True,
        check=False,
    )
    lines = plan.stdout.split()
    if plan.returncode != 0 or len(lines) < 2:
        raise SystemExit("ci/templates.lock.json pins no editor for this platform")
    lock = json.loads(LOCK.read_text(encoding="utf-8"))
    return lines[0], lines[1:], dict(lock.get("sha256", {}))


def _editor_binary() -> Path:
    override = os.environ.get("BLAZIUM_EDITOR", "").strip()
    if override:
        path = Path(override)
        if not path.is_file():
            raise SystemExit(f"BLAZIUM_EDITOR is not a file: {path}")
        return path
    tag, assets, digests = _pinned()
    host = Path(tempfile.gettempdir()) / f"blazium-editor-{tag}"
    host.mkdir(parents=True, exist_ok=True)
    missing = [name for name in assets if not (host / name).is_file()]
    if missing:
        if shutil.which("gh") is None:
            raise SystemExit(f"gh is not installed and {host} lacks: {', '.join(missing)}")
        command = ["gh", "release", "download", tag, "--repo", REPO, "--dir", str(host), "--clobber"]
        for name in missing:
            command += ["--pattern", name]
        subprocess.run(command, check=True)
    for name in assets:
        path = host / name
        want = digests.get(name, "")
        if not want:
            raise SystemExit(f"{name} has no sha256 in {LOCK.name}")
        got = _sha256(path)
        if got != want:
            raise SystemExit(f"{name} does not match the pinned sha256 (got {got})")
    editor = host / assets[0]
    if platform.system() != "Windows":
        editor.chmod(editor.stat().st_mode | 0o100)
    return editor


def main() -> int:
    binary = _editor_binary()
    print(f"Editor: {binary}")
    failed = False
    for script in SCRIPTS:
        print(f"Running {script}")
        proc = subprocess.run(
            [str(binary), "--headless", "--path", str(ROOT), "--script", script],
            cwd=ROOT,
            check=False,
        )
        if proc.returncode != 0:
            print(f"{script} failed with exit {proc.returncode}", file=sys.stderr)
            failed = True
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
