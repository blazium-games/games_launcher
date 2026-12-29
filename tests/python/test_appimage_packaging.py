"""The Linux AppImage is a second package, not a replacement for the .deb."""

from __future__ import annotations

import os
import stat
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "packaging" / "linux" / "build_appimage.sh"


def test_the_appimage_desktop_file_stays_inside_the_image() -> None:
    desktop = (ROOT / "packaging" / "linux" / "appimage" / "blazium-games.desktop").read_text(encoding="utf-8")
    assert "Exec=BlaziumLauncher %u" in desktop
    assert "Icon=blazium-games" in desktop
    assert "x-scheme-handler/blazium" in desktop
    assert "/opt/blazium" not in desktop
    assert (ROOT / "packaging" / "linux" / "appimage" / "blazium-games.png").is_file()


def test_stage_only_lays_out_the_same_programs_as_the_deb(tmp_path: Path) -> None:
    source = tmp_path / "export"
    source.mkdir()
    for name in ("BlaziumLauncher", "crash_reporter", "blazium-cli", "chauffeur"):
        path = source / name
        path.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        path.chmod(0o755)
    (source / "VERSION").write_text("1.2.3\n", encoding="utf-8")
    staged = tmp_path / "AppDir"
    done = subprocess.run(
        [str(SCRIPT), "--source", str(source), "--version", "1.2.3", "--output", str(staged), "--stage-only"],
        check=False,
        capture_output=True,
        text=True,
    )
    assert done.returncode == 0, done.stderr
    assert (staged / "usr/bin/.blazium-appimage").is_file()
    for name in ("BlaziumLauncher", "crash_reporter", "blazium-cli", "chauffeur"):
        program = staged / "usr" / "bin" / name
        assert program.is_file()
        assert program.stat().st_mode & stat.S_IXUSR
    assert (staged / "usr" / "bin" / "VERSION").read_text(encoding="utf-8") == "1.2.3\n"
    assert os.access(staged / "AppRun", os.X_OK)
    desktop = (staged / "blazium-games.desktop").read_text(encoding="utf-8")
    assert "Exec=BlaziumLauncher %u" in desktop
    assert (staged / "blazium-games.png").is_file()
    assert (staged / "usr" / "share" / "doc" / "blazium-games" / "LAUNCHER_LICENSE.txt").is_file()
    assert (staged / "usr" / "share" / "doc" / "blazium-games" / "ENGINE_LICENSE.txt").is_file()


def test_the_release_publishes_the_deb_before_the_appimage() -> None:
    workflow = (ROOT / ".github" / "workflows" / "cicd.yml").read_text(encoding="utf-8")
    deb = 'blazium-games_${VERSION}_amd64.deb'
    image = "BlaziumLauncher-${VERSION}-x86_64.AppImage"
    assert workflow.index(deb) < workflow.index(image)
    assert "packaging/linux/build_appimage.sh" in workflow
    # The store build is the .deb. The AppImage is the portable download in the catalog.
    upload = workflow.split("upload_one linux", 1)[1].split("\n", 1)[0]
    assert "*.deb" in upload
    assert "AppImage" not in upload
