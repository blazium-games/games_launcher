"""The sample data used by --ui-preview must never ship or load in a normal launch."""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def _text(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def test_export_presets_exclude_preview_files() -> None:
    presets = _text("export_presets.cfg")
    filters = re.findall(r'^exclude_filter="([^"]*)"', presets, re.M)
    assert filters, "export presets have an exclude_filter"
    for value in filters:
        assert "res://scripts/ui_preview_data.gd" in value
        assert "res://scripts/ui_shots.gd" in value


def test_preview_data_is_loaded_only_behind_the_flag() -> None:
    uses = []
    for path in (ROOT / "scripts").glob("*.gd"):
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if "ui_preview_data" in line and not line.lstrip().startswith("#"):
                uses.append((path.name, number, line.strip()))
    assert uses, "session.gd loads the preview data"
    assert all(name in ("session.gd", "ui_preview_data.gd") for name, _, _ in uses), uses
    session = _text("scripts/session.gd")
    start = session.index("func enable_ui_preview")
    end = session.index("\nfunc ", start + 1)
    assert "ui_preview_data" in session[start:end]
    assert "ui_preview_data" not in session[:start]
    project = _text("project.godot")
    assert "ui_preview_data" not in project and "ui_shots" not in project


def test_subwindows_are_real_windows() -> None:
    assert "window/subwindows/embed_subwindows=false" in _text("project.godot")
