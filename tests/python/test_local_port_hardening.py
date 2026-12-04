"""The launcher's local MCP and remote-control port must not answer a browser or a stranger."""

from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def _settings() -> dict[str, str]:
    out: dict[str, str] = {}
    section = ""
    for line in (ROOT / "project.godot").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
        elif "=" in line:
            key, value = line.split("=", 1)
            out[f"{section}/{key}"] = value
    return out


def test_mcp_requires_the_local_bearer() -> None:
    assert _settings()["blazium/justamcp/require_local_bearer"] == "true"


def test_mcp_refuses_foreign_origins() -> None:
    assert _settings()["blazium/justamcp/streamable_http_strict_origin"] == "true"


def test_remote_control_binds_to_loopback() -> None:
    assert _settings()["blazium/remote_control/bind_address"] == '"127.0.0.1"'
