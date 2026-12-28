"""Startup must not hand the single-instance IPC token or launch link to another user.

The launcher binds 127.0.0.1 on its single-instance port. If that bind fails, a
second copy connects to whatever is already listening and writes its IPC token
and the blazium:// link it was opened with. These tests occupy that port as a
different local account and start the real project. They fail while those
bytes are still written to that socket.

Run:
    python3 tests/python/test_single_instance_foreign_listener.py

Requires permission to run a process as the nobody account, and uses the
Godot 4.3 editor pinned by ci/run_godot_tests.py.
"""

from __future__ import annotations

import importlib.util
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PORT_FALLBACK = 39219
REDEEM_LINK = "blazium://redeem?code=PLACEHOLDER-REDEEM"
GAME_LINK = "blazium://game/12345678-1234-1234-1234-123456789abc"
ENGINE_TIMEOUT_SEC = 60


def _runner_module():
    path = ROOT / "ci" / "run_godot_tests.py"
    spec = importlib.util.spec_from_file_location("run_godot_tests", path)
    if spec is None or spec.loader is None:
        raise RuntimeError("could not load the Godot test runner")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _godot_binary() -> Path:
    return Path(_runner_module()._editor_binary())


def _ipc_port() -> int:
    text = (ROOT / "scripts" / "single_instance_port.gd").read_text(encoding="utf-8")
    marker = "const DEFAULT_PORT :="
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith(marker):
            return int(stripped.split(":=", 1)[1].strip())
    return PORT_FALLBACK


def _read_line(stream) -> bytes:
    buf = b""
    while not buf.endswith(b"\n"):
        piece = stream.read(1)
        if not piece:
            break
        buf += piece
    return buf


def _listener_source() -> str:
    return """import socket, sys
port = int(sys.argv[1])
server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
server.bind(("127.0.0.1", port))
server.listen(1)
sys.stdout.buffer.write(b"READY\\n")
sys.stdout.buffer.flush()
server.settimeout(50)
try:
    conn, _addr = server.accept()
except socket.timeout:
    sys.stdout.buffer.write(b"DATA 0\\n")
    sys.stdout.buffer.flush()
    raise SystemExit(0)
conn.settimeout(3)
chunks = []
while True:
    try:
        piece = conn.recv(8192)
    except socket.timeout:
        break
    if not piece:
        break
    chunks.append(piece)
blob = b"".join(chunks)
sys.stdout.buffer.write(("DATA %d\\n" % len(blob)).encode())
sys.stdout.buffer.write(blob)
sys.stdout.buffer.flush()
"""


class _Capture:
    def __init__(self) -> None:
        self.ready = threading.Event()
        self.payload = b""
        self.error = ""
        self._thread: threading.Thread | None = None

    def start(self, proc: subprocess.Popen) -> None:
        def _read() -> None:
            try:
                first = _read_line(proc.stdout)
                if first.startswith(b"READY"):
                    self.ready.set()
                header = _read_line(proc.stdout)
                if not header.startswith(b"DATA "):
                    self.error = "listener did not report a payload"
                    self.ready.set()
                    return
                count = int(header.strip().split()[1])
                blob = b""
                while len(blob) < count:
                    piece = proc.stdout.read(count - len(blob))
                    if not piece:
                        break
                    blob += piece
                self.payload = blob
            except Exception as exc:
                self.error = exc.__class__.__name__
                self.ready.set()

        self._thread = threading.Thread(target=_read, daemon=True)
        self._thread.start()

    def finish(self) -> None:
        if self._thread is not None:
            self._thread.join(timeout=ENGINE_TIMEOUT_SEC + 10)


def _token_in(home: Path) -> str:
    matches = list(home.rglob("launcher_ipc.token"))
    if not matches:
        return ""
    return matches[0].read_text(encoding="utf-8").strip()


def _redact(text: str, secret: str) -> str:
    if secret:
        text = text.replace(secret, "[ipc-token]")
    return text


def _start_against_foreign_listener(godot: Path, port: int, args: list[str]) -> dict:
    if os.geteuid() == 65534:
        raise RuntimeError("the test must not itself run as nobody")
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        probe.bind(("127.0.0.1", port))
    except OSError as exc:
        raise RuntimeError(f"single-instance port {port} is already in use") from exc
    finally:
        probe.close()

    script = Path(tempfile.mkstemp(prefix="ipc-listener-", suffix=".py")[1])
    script.write_text(_listener_source(), encoding="utf-8")
    script.chmod(0o755)
    home = Path(tempfile.mkdtemp(prefix="launcher-user-"))
    listener: subprocess.Popen | None = None
    try:
        listener = subprocess.Popen(
            ["sudo", "-n", "-u", "nobody", "python3", "-u", str(script), str(port)],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
        )
        capture = _Capture()
        assert listener.stdout is not None
        capture.start(listener)
        if not capture.ready.wait(timeout=15):
            raise RuntimeError("foreign listener did not bind the single-instance port")
        for sub in (".local/share", ".config", ".cache"):
            (home / sub).mkdir(parents=True, exist_ok=True)
        env = os.environ.copy()
        env["HOME"] = str(home)
        env["XDG_DATA_HOME"] = str(home / ".local/share")
        env["XDG_CONFIG_HOME"] = str(home / ".config")
        env["XDG_CACHE_HOME"] = str(home / ".cache")
        try:
            proc = subprocess.run(
                [str(godot), "--headless", "--path", str(ROOT), *args],
                cwd=ROOT,
                env=env,
                capture_output=True,
                text=True,
                timeout=ENGINE_TIMEOUT_SEC,
            )
            timed_out = False
        except subprocess.TimeoutExpired as exc:
            proc = exc
            timed_out = True
        capture.finish()
        try:
            listener.wait(timeout=5)
        except subprocess.TimeoutExpired:
            listener.kill()
            listener.wait(timeout=5)
        secret = _token_in(home)
        if timed_out:
            output = ""
            code = None
        else:
            output = (proc.stdout or "") + (proc.stderr or "")
            code = proc.returncode
        return {
            "payload": capture.payload,
            "secret": secret,
            "output": _redact(output, secret),
            "code": code,
            "timed_out": timed_out,
            "listener_error": capture.error,
        }
    finally:
        if listener is not None and listener.poll() is None:
            listener.kill()
            listener.wait(timeout=5)
        if listener is not None and listener.stdout is not None:
            listener.stdout.close()
        script.unlink(missing_ok=True)
        shutil.rmtree(home, ignore_errors=True)


def _assert_withheld(result: dict) -> None:
    if result["listener_error"]:
        raise AssertionError("listener failed while reading the startup connection")
    output = result["output"]
    if "Godot Engine" not in output and "Blazium Engine" not in output and not result["timed_out"]:
        tail = "\n".join(output.splitlines()[-20:])
        raise AssertionError("launcher did not start\n" + tail)
    payload: bytes = result["payload"]
    secret = str(result["secret"])
    if not payload:
        return
    kind = "launch data"
    if secret and secret.encode() in payload:
        kind = "ipc token"
    raise AssertionError(
        f"unverified loopback listener received {len(payload)} bytes containing the {kind}"
    )


class RunnerModuleTests(unittest.TestCase):
    def test_helpers_resolve_runner_and_default_port(self) -> None:
        self.assertEqual(_ipc_port(), PORT_FALLBACK)
        self.assertTrue(callable(_runner_module()._editor_binary))


@unittest.skipUnless(hasattr(os, "geteuid"), "needs a POSIX system with sudo to run as the nobody account")
@unittest.skipIf(
    os.environ.get("BLAZIUM_SKIP_ENGINE_TESTS") == "1",
    "games_module is private and this run has no read token",
)
class ForeignListenerTests(unittest.TestCase):
    godot: Path
    port: int

    @classmethod
    def setUpClass(cls) -> None:
        cls.godot = _godot_binary()
        cls.port = _ipc_port()

    def _launch(self, args: list[str]) -> None:
        result = _start_against_foreign_listener(self.godot, self.port, args)
        _assert_withheld(result)

    def test_desktop_redeem_link_is_not_sent_to_another_user(self) -> None:
        self._launch([REDEEM_LINK])

    def test_desktop_game_link_is_not_sent_to_another_user(self) -> None:
        self._launch([GAME_LINK])

    def test_user_arg_redeem_link_is_not_sent_to_another_user(self) -> None:
        self._launch(["--", REDEEM_LINK])

    def test_plain_startup_does_not_send_the_token_to_another_user(self) -> None:
        self._launch([])


if __name__ == "__main__":
    unittest.main()
