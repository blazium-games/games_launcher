"""The routes matrix matches the launcher's source, and every surface obeys the same safety rules."""

from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from routes_matrix import CAPABILITIES, CLI_COMMANDS, MCP_TOOLS, URI_ROUTES  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
ROUTER = (ROOT / "scripts" / "uri_router.gd").read_text(encoding="utf-8")
MCP = (ROOT / "scripts" / "player_mcp.gd").read_text(encoding="utf-8")
ISS = (ROOT / "packaging" / "windows" / "blazium-games.iss").read_text(encoding="utf-8")


def _consumer_hosts() -> set[str]:
    body = ROUTER.split("func _consumer", 1)[1].split("func _route", 1)[0]
    hosts: set[str] = set()
    for line in body.splitlines():
        match = re.match(r'^\t\t((?:"[a-z_]+"(?:, )?)+):\s*$', line)
        if match:
            hosts.update(re.findall(r'"([a-z_]+)"', match.group(1)))
    return hosts


def _tool_names() -> list[str]:
    block = MCP.split("const TOOLS := [", 1)[1].split("\n]\n", 1)[0]
    return re.findall(r'^\t\["([a-z_]+)",', block, flags=re.M)


def _public_tools() -> set[str]:
    line = re.search(r"const PUBLIC_TOOLS := \[(.*?)\]", MCP).group(1)
    return set(re.findall(r'"([a-z_]+)"', line))


def _tool_arm(name: str) -> str:
    run = MCP.split("func _run(", 1)[1]
    match = re.search(r'\n\t\t"%s"(?:, "[a-z_]+")*:\n(.*?)(?=\n\t\t"[a-z_]+"(?:, "[a-z_]+")*:|\n\treturn \{"ok": false, "error": "unknown tool"\})' % name, run, flags=re.S)
    assert match, f"no arm for tool {name}"
    return match.group(1)


def test_uri_hosts_match_the_router() -> None:
    parsed = _consumer_hosts()
    # chat_friend and chat_game are internal names for the two chat links.
    assert set(URI_ROUTES) - {"chat"} <= parsed
    assert "chat" in ROUTER


def test_mcp_tools_match_the_launcher() -> None:
    names = _tool_names()
    assert len(names) == len(set(names)) == len(MCP_TOOLS) == 30
    assert set(names) == set(MCP_TOOLS)
    assert _public_tools() == {name for name, row in MCP_TOOLS.items() if row["public"]}


def test_confirming_tools_ask_first() -> None:
    for name, row in MCP_TOOLS.items():
        if row["confirm"]:
            assert "Confirm.ask(" in _tool_arm(name), f"{name} must wait for the person"


def test_no_route_spends_money_or_sends_chat() -> None:
    route = ROUTER.split("func _route", 1)[1].split("func route_plan", 1)[0]
    for forbidden in ("Session.purchase", "Session.redeem", "Session.top_up", "IrcClient.send", "Session.send_friend", "Session.remove_friend"):
        assert forbidden not in route, f"a link must not call {forbidden}"
    for name, row in URI_ROUTES.items():
        if row["confirm"]:
            assert name in ("buy", "install", "redeem")


def test_account_tools_refuse_when_signed_out() -> None:
    refusal = MCP.split("func refusal(", 1)[1].split("\n\n\n", 1)[0]
    assert "PUBLIC_TOOLS.has(name)" in refusal and "Session.is_authenticated()" in refusal
    for name, row in MCP_TOOLS.items():
        if row["confirm"] and not row["public"]:
            assert name not in _public_tools()


def test_every_capability_uses_real_surfaces() -> None:
    for name, row in CAPABILITIES.items():
        assert any(row.values()), f"{name} is reachable nowhere"
        if row["mcp"]:
            assert row["mcp"] in MCP_TOOLS, f"{name}: unknown tool {row['mcp']}"
        if row["uri"]:
            assert row["uri"] in URI_ROUTES, f"{name}: unknown link {row['uri']}"
        if row["cli"]:
            assert row["cli"] in CLI_COMMANDS, f"{name}: unknown cli command {row['cli']}"
    covered = {row["mcp"] for row in CAPABILITIES.values() if row["mcp"]}
    assert set(MCP_TOOLS) - covered <= {"join_channel", "open_chat", "open_friends", "friends_playing", "quote", "session", "game_status"}, "every tool belongs to a capability"


def test_installer_offers_path_as_a_task() -> None:
    assert 'Name: "addpath"' in ISS
    assert "WizardIsTaskSelected('addpath')" in ISS
    assert "EnvAddPath(SharedRoot)" in ISS


def _run_entries() -> list[str]:
    section = ISS.split("[Run]", 1)[1].split("\n[", 1)[0]
    return [line for line in section.splitlines() if line.startswith("Filename:")]


def test_repair_restarts_a_launcher_it_closed() -> None:
    restarts = [line for line in _run_entries() if "Check: StartLauncherAfterwards" in line]
    assert len(restarts) == 1, "one [Run] entry starts the launcher again after a repair"
    restart = restarts[0]
    assert "skipifsilent" not in restart, "a silent repair must restart it too"
    assert "runasoriginaluser" in restart, "the elevated setup must not start it as administrator"
    assert "nowait" in restart, "setup must not wait on the launcher"
    # The check is set where the launcher is closed, and an uninstall never starts it again.
    assert "LauncherRunning := StopRunningLauncher;" in ISS
    remote_guard = ISS.split("'--ensure-launcher-remote'", 1)[0].rsplit("if ", 1)[1]
    assert "not StartLauncherAfterwards" in remote_guard
    uninstall = ISS.split("function InitializeUninstall", 1)[1].split("end;", 1)[0]
    assert "LauncherRunning" not in uninstall
    assert all("{app}" in line for line in restarts)


def test_linux_package_scripts_do_not_stop_or_start_the_launcher() -> None:
    # The Linux package replaces files on disk; it never ends a running launcher, so it has nothing to restart.
    for name in ("postinst", "postrm"):
        script = (ROOT / "packaging" / "linux" / name).read_text(encoding="utf-8")
        assert "pkill" not in script and "killall" not in script and "systemctl" not in script


def test_cli_panel_reads_the_same_catalog_as_the_build() -> None:
    tools = (ROOT / "scripts" / "cli_tools.gd").read_text(encoding="utf-8")
    fetch = (ROOT / "ci" / "fetch_latest_cli.py").read_text(encoding="utf-8")
    url = re.search(r'CATALOG_URL := "([^"]+)"', tools).group(1)
    assert url in fetch
