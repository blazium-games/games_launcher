"""The launcher refuses an export template that predates its sign-in code."""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
_spec = importlib.util.spec_from_file_location("templates_pin", ROOT / "ci" / "templates_pin.py")
pin = importlib.util.module_from_spec(_spec)
sys.modules["templates_pin"] = pin
_spec.loader.exec_module(pin)


def _template(*, skip: bytes = b"") -> bytes:
    parts = [m for m in pin.REQUIRED_TEMPLATE_MARKERS if m != skip]
    return b"\x00".join([b"MZ", *parts, b"tail"])


def test_complete_template_passes() -> None:
    pin.check_template_markers(_template(), "blazium.windows.template_release.x86_64.blazium.exe")


@pytest.mark.parametrize("marker", pin.REQUIRED_TEMPLATE_MARKERS)
def test_each_missing_marker_is_refused(marker: bytes) -> None:
    with pytest.raises(pin.Refused) as err:
        pin.check_template_markers(_template(skip=marker), "t.exe")
    assert marker.decode() in str(err.value)
    assert "pin a newer games_module release" in str(err.value)


def test_launcher_identity_matches_the_service_constant() -> None:
    # The same UID is a constant in games_service (launcherLoginUID) and in the module.
    assert b"00000000-0000-4000-8000-000000626c7a" in pin.REQUIRED_TEMPLATE_MARKERS

def test_sealed_template_symbols_require_a_reviewed_pin(tmp_path: Path) -> None:
    name = "a" * 64 + ".cms"
    (tmp_path / name).write_bytes(b"sealed test payload")
    output = tmp_path / "sealed"
    with pytest.raises(pin.Refused, match="pin the release"):
        pin.stage_symbols({"sha256": {}}, tmp_path, output)
    with pytest.raises(pin.Refused, match="reviewed lock"):
        pin.stage_symbols({"sha256": {name: "0" * 64}}, tmp_path, output)
    assert not output.exists()
    pin.stage_symbols({"sha256": {name: pin._sha(b"sealed test payload")}}, tmp_path, output)
    assert (output / name).read_bytes() == b"sealed test payload"

def test_sealed_artifact_digest_cannot_substitute_for_template(tmp_path: Path, monkeypatch) -> None:
    import json
    from argparse import Namespace

    lock = {"tag": "templates-test", "sha256": {
        "blazium.windows.editor.x86_64.exe": "1" * 64,
        "blazium.windows.template_release.x86_64.exe": "2" * 64,
        "a" * 64 + ".cms": "3" * 64,
    }}
    monkeypatch.setattr(pin, "load_lock", lambda: lock)
    provenance = {"tag": lock["tag"], "editor_sha256": "1" * 64, "template_sha256": "3" * 64, "files": {"setup.exe": "4" * 64}}
    (tmp_path / "engine-provenance.json").write_text(json.dumps(provenance), encoding="utf-8")
    with pytest.raises(pin.Refused, match="pinned engine"):
        pin.cmd_check_release(Namespace(dist=str(tmp_path)))
