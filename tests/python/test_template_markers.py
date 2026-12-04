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
