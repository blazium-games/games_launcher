"""Locks the launcher fixes that are visible from source and the workflow."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]


def _text(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def test_fetch_scripts_do_not_fail_open_on_an_empty_hash():
    for name in ("ci/fetch_latest_cli.py", "ci/fetch_latest_crash_reporter.py"):
        text = _text(name)
        assert "if expected:" not in text
        assert "validate_entry" in text
        assert "finalize_bytes" in text


def test_cli_resolution_stays_inside_the_install_dir():
    text = _text("scripts/launcher_updates.gd")
    assert 'OS.get_environment("BLAZIUM")' not in text
    assert "/usr/bin/blazium-cli" not in text
    assert "/opt/blazium/bin/blazium-cli" not in text
    assert "return \"blazium-cli\"" not in text
    assert "resolve_cli_in" in text


def test_download_rejects_escape_and_stalls():
    text = _text("scripts/installs.gd")
    assert "download_stalled" in text
    assert 'begins_with("https://")' in text
    assert ".part" in text
    assert "install_basename" in text


def test_irc_commands_are_tokens_and_reconnect():
    text = _text("scripts/irc_client.gd")
    assert "parse_line" in text
    assert "note_disconnect" in text
    assert "target_ok" in text
    assert '" 903 "' not in text
    assert '" JOIN "' not in text


def test_listing_does_not_scan_shelves_for_the_owner():
    text = _text("scripts/session.gd")
    owner = text.split("func owner_name", 1)[1].split("\nfunc ", 1)[0]
    assert "get_shelf" not in owner
    assert "shelf(" not in owner
    assert "purchase_key" in text
    assert "card_top_up_cents" in text


def test_install_record_and_stable_default_are_present():
    text = _text("scripts/installs.gd")
    assert "installed.json" in text
    assert "The download has no checksum" in text
    assert '"dev"' in text and '"custom"' in text
    router = _text("scripts/uri_router.gd")
    assert "allowed_channel" in router
    assert "stable or beta" not in router


def test_workflow_does_not_hand_secrets_to_a_mutable_third_party_action():
    text = _text(".github/workflows/cicd.yml")
    assert "bioblaze/sslcom-code-signer@v" not in text
    assert "57740ed8de661c667ea10e29fca4b1dab12ad560" in text
    # The Spaces keys may be read only by the release job, and only because that job is in the
    # production environment, which needs an approval.
    top, jobs = text.split("jobs:", 1)
    spaces_refs = [n for n in ("DO_ACCESS_KEY", "DO_SECRET_KEY", "DO_SPACE_NAME", "DO_SPACE_REGION") if "secrets." + n in text]
    if spaces_refs:
        release_job = text[text.index("\n  release:") :]
        for name in spaces_refs:
            assert "secrets." + name in release_job, name
        assert "environment: production" in release_job.split("steps:", 1)[0]
    assert "contents: write" not in top
    assert "contents: read" in top
    assert "environment: production" in jobs
    assert "github.event_name != 'pull_request'" in text
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped.startswith("uses:"):
            continue
        ref = stripped.split("uses:", 1)[1].strip().split("#", 1)[0].strip()
        if ref.startswith("actions/"):
            continue
        _name, sep, rev = ref.rpartition("@")
        assert sep == "@"
        assert len(rev) == 40
        assert all(ch in "0123456789abcdef" for ch in rev)


def test_release_write_permission_is_job_scoped():
    text = _text(".github/workflows/cicd.yml")
    release = text.split("  release:", 1)[1].split("\n  package-", 1)[0]
    # release is the last job; fall back to the tail if the split missed.
    if "contents: write" not in release:
        release = text.split("  release:", 1)[1]
    assert "contents: write" in release


def test_installer_script_pins_host_hash_floor_and_publisher():
    script = _text("packaging/windows/select_hub.ps1")
    iss = _text("packaging/windows/blazium-games.iss")
    assert "cdn.blazium.app" in script
    assert "Get-AuthenticodeSignature" in script
    assert 'Divine Games, inc.' in script
    assert "Test-Older" in script
    assert "select_hub.ps1" in iss
    assert "$d.download_url" not in iss
    assert 'DestDir: "{app}"' in iss


def _powershell() -> str | None:
    for name in ("powershell.exe", "pwsh"):
        found = shutil.which(name)
        if found:
            return found
    return None


def _run_hub(tmp_path: Path, manifest: dict, floor: str = "") -> subprocess.CompletedProcess[str]:
    shell = _powershell()
    if shell is None:
        pytest.skip("powershell is not installed")
    manifest_path = tmp_path / "hub.json"
    manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
    floor_path = tmp_path / "floor.txt"
    if floor:
        floor_path.write_text(floor, encoding="utf-8")
    return subprocess.run(
        [
            shell,
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(ROOT / "packaging" / "windows" / "select_hub.ps1"),
            "-ManifestPath",
            str(manifest_path),
            "-OutFile",
            str(tmp_path / "setup.exe"),
            "-VersionFile",
            str(tmp_path / "version.txt"),
            "-FloorFile",
            str(floor_path),
        ],
        capture_output=True,
        text=True,
        check=False,
    )


def _manifest(url: str, sha: str, version: str = "1.2.3") -> dict:
    return {
        "latest": version,
        "versions": {
            version: {
                "downloads": [
                    {
                        "platform": "windows",
                        "arch": "x86_64",
                        "download_url": url,
                        "sha256": sha,
                    }
                ]
            }
        },
    }


def test_hub_script_rejects_an_empty_hash(tmp_path: Path):
    proc = _run_hub(tmp_path, _manifest("https://cdn.blazium.app/hub/setup.exe", ""))
    assert proc.returncode != 0
    assert not (tmp_path / "setup.exe").exists()


def test_hub_script_rejects_an_off_host_url(tmp_path: Path):
    proc = _run_hub(tmp_path, _manifest("https://evil.example/setup.exe", "ab" * 32))
    assert proc.returncode != 0
    assert not (tmp_path / "setup.exe").exists()


def test_installer_never_waits_silently_and_shows_download_progress():
    iss = _text("packaging/windows/blazium-games.iss")
    # The start of the launcher after install must not block the installer.
    start = iss.index("'--ensure-launcher-remote'")
    call = iss[iss.rfind("ExecAsOriginalUser", 0, start) : iss.index(";", start)]
    assert "ewNoWait" in call and "ewWaitUntilTerminated" not in call
    # The Hub download shows its own page with a progress bar and a safe Cancel.
    assert "CreateDownloadPage" in iss
    assert "HubPage.Download" in iss
    assert "OnHubProgress" in iss
    assert "AbortedByUser" in iss
    # Every phase sets a status line, and the last page says what happened.
    assert iss.count("SetStatus(") >= 4
    assert "wpFinished" in iss
    # A tester can launch the app from the last page. Silent installs do not.
    assert "postinstall" in iss and "skipifsilent" in iss
    # A silent /INSTALLHUB that cannot get the Hub stops before anything is installed.
    assert "function PrepareToInstall" in iss
    assert "WizardSilent" in iss


def test_installer_unpacks_the_hub_script_before_files_are_copied_and_closes_the_launcher():
    iss = _text("packaging/windows/blazium-games.iss")
    # PrepareToInstall runs before any file is copied, so {tmp} has nothing unless it is extracted.
    assert 'Source: "select_hub.ps1"; DestDir: "{tmp}"; Flags: dontcopy' in iss
    assert "ExtractTemporaryFile('select_hub.ps1')" in iss
    # Restart Manager cannot end the launcher, so setup and uninstall close its window first.
    assert "function StopRunningLauncher" in iss
    assert "CloseMainWindow" in iss
    assert "function InitializeUninstall" in iss
    assert iss.index("StopRunningLauncher;") < iss.index("PrepareHub(Detail)")


def test_hub_is_found_in_both_folder_layouts():
    iss = _text("packaging/windows/blazium-games.iss")
    assert "Hub\\BlaziumHub.exe" in iss
    assert "Engine\\BlaziumHub.exe" in iss
    assert "HubInstalledIn(SharedRoot)" in iss


def test_hub_script_tries_the_manifest_the_cdn_serves():
    script = _text("packaging/windows/select_hub.ps1")
    assert "https://cdn.blazium.app/catalog/tools/hub/manifest.json" in script
    assert "-TimeoutSec" in script
    assert "-Phase" in script or "$Phase" in script


def test_launcher_export_cannot_rename_or_drop_scenes():
    # With obfuscation on and no identity on the build machine, the export renames the
    # scenes and leaves out the manifest. The installed launcher then cannot open boot.tscn.
    project = _text("project.godot")
    section = project.split("[obfuscation]", 1)[1].split("\n[", 1)[0]
    assert "enabled=false" in section
    workflow = _text(".github/workflows/cicd.yml")
    assert "Smoke test the exported launcher" in workflow
    assert "--headless --ensure-launcher-remote" in workflow


def _run_hub_phase(tmp_path: Path, phase: str, *extra: str) -> subprocess.CompletedProcess[str]:
    shell = _powershell()
    if shell is None:
        pytest.skip("powershell is not installed")
    return subprocess.run(
        [
            shell,
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(ROOT / "packaging" / "windows" / "select_hub.ps1"),
            "-Phase",
            phase,
            "-OutFile",
            str(tmp_path / "setup.exe"),
            "-VersionFile",
            str(tmp_path / "version.txt"),
            *extra,
        ],
        capture_output=True,
        text=True,
        check=False,
    )


def test_hub_plan_phase_writes_version_url_and_hash_without_downloading(tmp_path: Path):
    url = "https://cdn.blazium.app/hub/windows/1.2.3/setup.exe"
    sha = "ab" * 32
    manifest_path = tmp_path / "hub.json"
    manifest_path.write_text(json.dumps(_manifest(url, sha)), encoding="utf-8")
    plan = tmp_path / "plan.txt"
    proc = _run_hub_phase(
        tmp_path, "Plan", "-ManifestPath", str(manifest_path), "-PlanFile", str(plan)
    )
    assert proc.returncode == 0, proc.stderr
    assert plan.read_text(encoding="ascii").split() == ["1.2.3", url, sha]
    assert not (tmp_path / "setup.exe").exists()


def test_hub_verify_phase_rejects_a_missing_or_wrong_file(tmp_path: Path):
    missing = _run_hub_phase(tmp_path, "Verify", "-Sha256", "ab" * 32, "-Version", "1.2.3")
    assert missing.returncode != 0
    (tmp_path / "setup.exe").write_bytes(b"not a hub setup")
    wrong = _run_hub_phase(tmp_path, "Verify", "-Sha256", "ab" * 32, "-Version", "1.2.3")
    assert wrong.returncode != 0
    assert not (tmp_path / "setup.exe").exists()
    assert not (tmp_path / "version.txt").exists()


def test_postrm_keeps_the_install_on_upgrade():
    text = _text("packaging/linux/postrm")
    assert 'case "${1:-}"' in text
    assert "remove|purge|0" in text
    assert "xdg-mime" not in text
    assert text.index("case") < text.index("rm -rf /opt/blazium/games")
    postinst = _text("packaging/linux/postinst")
    assert "xdg-mime" not in postinst
    assert "BlaziumLauncher --ensure-launcher-remote" not in postinst


def test_windows_installer_reports_hub_failure_and_broadcasts_path():
    text = _text("packaging/windows/blazium-games.iss")
    assert "ChangesEnvironment=yes" in text
    assert "ExecAsOriginalUser" in text
    assert "NotifyHubFailure" in text
    assert "SuppressibleMsgBox" in text
    assert "DownloadToFile" not in text
    assert "{commonappdata}\\blazium\\launcher_remote.json" in text
    remote = _text("scripts/launcher_remote.gd")
    assert "ProgramData" not in remote
    assert "/etc/blazium/launcher_remote.json" not in remote


def test_windows_export_redacts_private_engine_paths(tmp_path: Path):
    import importlib.util

    spec = importlib.util.spec_from_file_location(
        "redact_private_paths", ROOT / "ci" / "redact_private_paths.py"
    )
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    path = b"D:\\a\\games_module\\games_module\\engine\\modules\\obfuscation\\register.cpp"
    blob = path + b"\0" + "games_module".encode("utf-16le") + b"\0\0"
    updated = module.redact(blob)
    assert len(updated) == len(blob)
    assert b"games_module" not in updated
    assert b"obfuscation" not in updated
    assert "games_module".encode("utf-16le") not in updated
    assert b"register.cpp" in updated


def test_hub_script_rejects_a_downgrade(tmp_path: Path):
    proc = _run_hub(
        tmp_path,
        _manifest("https://cdn.blazium.app/hub/setup.exe", "ab" * 32, "1.0.0"),
        floor="2.0.0",
    )
    assert proc.returncode != 0
    assert not (tmp_path / "setup.exe").exists()


def test_launcher_mcp_bearer_is_published_owner_only():
    remote = _text("scripts/launcher_remote.gd")
    # The MCP endpoint wants its own per-launch bearer. An agent can only learn it from the owner-only file.
    assert "instance_bearer" in remote
    assert "mcp_token" in remote
    assert "OwnerOnlyFile.write" in remote



def test_scripts_hold_no_replacement_characters():
    # A U+FFFD in a script is a damaged character that shows up on screen as a box or a question mark.
    root = Path(__file__).resolve().parents[2] / "scripts"
    bad = [p.name for p in root.glob("*.gd") if "\ufffd" in p.read_text(encoding="utf-8")]
    assert bad == []


def test_setup_starts_the_launcher_again_after_its_own_update():
    iss = _text("packaging/windows/blazium-games.iss")
    assert '"--launch"' in _text("scripts/launcher_updates.gd")
    assert "if Arg = '/LAUNCH' then\n      LaunchParam := True;" in iss
    assert "Result := LauncherRunning or LaunchParam;" in iss
    assert "Flags: nowait runasoriginaluser; Check: StartLauncherAfterwards" in iss


def test_a_setup_that_did_not_install_opens_the_launcher_again():
    iss = _text("packaging/windows/blazium-games.iss")
    code = iss.split("procedure DeinitializeSetup;", 1)[1].split("\nend;", 1)[0]
    assert "if FilesInstalled or not StartLauncherAfterwards then" in code
    assert "ExecAsOriginalUser(Launcher," in code and "ewNoWait" in code
    # Set only after the files were copied.
    assert iss.index("FilesInstalled := True;") > iss.index("if CurStep <> ssPostInstall then")
