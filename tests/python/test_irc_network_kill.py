"""Real loopback TLS+TCP network-kill test for IrcClient reconnect, outbox flush, and GAMEJOIN replay."""

from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]


def _runner_module():
    path = ROOT / "ci" / "run_godot_tests.py"
    spec = importlib.util.spec_from_file_location("run_godot_tests", path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _find_editor() -> Path | None:
    override = os.environ.get("BLAZIUM_EDITOR", "").strip()
    if override and Path(override).is_file():
        return Path(override)
    candidate = Path("C:/bltest/tpli/blazium.windows.editor.x86_64.exe")
    if candidate.is_file():
        return candidate
    return None


def _make_cert_with_openssl(cert_path: Path, key_path: Path) -> bool:
    openssl = shutil.which("openssl")
    if not openssl:
        return False
    res = subprocess.run(
        [
            openssl,
            "req",
            "-x509",
            "-newkey",
            "rsa:2048",
            "-keyout",
            str(key_path),
            "-out",
            str(cert_path),
            "-days",
            "1",
            "-nodes",
            "-subj",
            "/CN=127.0.0.1",
            "-addext",
            "subjectAltName=IP:127.0.0.1,DNS:localhost",
        ],
        capture_output=True,
        check=False,
    )
    return res.returncode == 0 and cert_path.is_file() and key_path.is_file()


class _FakeIrcTlsServer:
    def __init__(self, cert_path: Path, key_path: Path) -> None:
        self.ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.ctx.load_cert_chain(certfile=str(cert_path), keyfile=str(key_path))
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(4)
        self.sock.settimeout(0.2)
        self.port = int(self.sock.getsockname()[1])
        self.stop_event = threading.Event()
        self.connections = 0
        self.joins: list[str] = []
        self.privmsgs: list[str] = []
        self.parts: list[str] = []
        self.first_session_ready = threading.Event()
        self.second_session_done = threading.Event()
        self._thread = threading.Thread(target=self._serve, daemon=True)

    def start(self) -> None:
        self._thread.start()

    def close(self) -> None:
        self.stop_event.set()
        try:
            self.sock.close()
        except OSError:
            pass
        self._thread.join(timeout=5)

    def _serve(self) -> None:
        while not self.stop_event.is_set():
            try:
                raw, _ = self.sock.accept()
            except TimeoutError:
                continue
            except OSError:
                break
            self.connections += 1
            conn_num = self.connections
            try:
                tls = self.ctx.wrap_socket(raw, server_side=True)
            except OSError:
                raw.close()
                continue
            self._handle_client(tls, conn_num)

    def _send_line(self, tls: ssl.SSLSocket, line: str) -> None:
        tls.sendall((line + "\r\n").encode("utf-8"))

    def _handle_client(self, tls: ssl.SSLSocket, conn_num: int) -> None:
        tls.settimeout(0.2)
        buf = b""
        nick = "gobbler"
        joined = False
        try:
            while not self.stop_event.is_set():
                try:
                    chunk = tls.recv(4096)
                except TimeoutError:
                    continue
                if not chunk:
                    break
                buf += chunk
                while b"\n" in buf:
                    raw_line, buf = buf.split(b"\n", 1)
                    line = raw_line.decode("utf-8", errors="replace").rstrip("\r")
                    if line == "CAP REQ :sasl":
                        self._send_line(tls, ":irc.test CAP * ACK :sasl")
                    elif line.startswith("NICK "):
                        nick = line.split(" ", 1)[1].strip()
                    elif line == "AUTHENTICATE PLAIN":
                        self._send_line(tls, "AUTHENTICATE +")
                    elif line.startswith("AUTHENTICATE "):
                        self._send_line(tls, f":irc.test 903 {nick} :SASL authentication successful")
                    elif line == "CAP END":
                        self._send_line(tls, f":irc.test 001 {nick} :Welcome")
                    elif line.startswith("GAMEJOIN "):
                        uid = line.split(" ", 1)[1].strip()
                        self.joins.append(uid)
                        digest = hashlib.sha256(uid.lower().encode("utf-8")).hexdigest()[:16]
                        self._send_line(tls, f":{nick}!u@h JOIN :#g{digest}")
                        joined = True
                        if conn_num == 1:
                            # Kill the socket mid-session right after GAMEJOIN completes!
                            self.first_session_ready.set()
                            return
                    elif line.startswith("GAMEPART "):
                        self.parts.append(line.split(" ", 1)[1].strip())
                    elif line.startswith("PRIVMSG "):
                        self.privmsgs.append(line)
                        if conn_num >= 2 and joined:
                            self.second_session_done.set()
        except OSError:
            pass
        finally:
            try:
                tls.close()
            except OSError:
                pass


def test_irc_tls_network_kill_reconnects_rejoins_and_flushes_outbox() -> None:
    editor = _find_editor()
    if editor is None:
        pytest.skip("Pinned Blazium editor not present (set BLAZIUM_EDITOR to run)")

    with tempfile.TemporaryDirectory(prefix="irc-netkill-") as tmp_dir:
        tmp = Path(tmp_dir)
        cert_path = tmp / "cert.pem"
        key_path = tmp / "key.pem"
        if not _make_cert_with_openssl(cert_path, key_path):
            pytest.skip("openssl CLI unavailable to generate test TLS certificate")

        server = _FakeIrcTlsServer(cert_path, key_path)
        server.start()
        try:
            driver = tmp / "driver.gd"
            driver.write_text(
                f"""extends SceneTree

class StubHost:
\textends Object
\tfunc is_authenticated() -> bool:
\t\treturn true

var _failed := false

func _init() -> void:
\tcall_deferred("_run")

func check(cond: bool, msg: String) -> void:
\tif not cond:
\t\t_failed = true
\t\tpush_error(msg)

func _run() -> void:
\tvar session: Node = root.get_node("Session")
\tvar irc: Node = root.get_node("IrcClient")
\tvar chat_store: Node = root.get_node("ChatStore")
\tvar host := StubHost.new()
\tsession.use_host_for_tests(host)
\tvar game_uid := "550e8400-e29b-41d4-a716-446655440077"
\tsession._scripted = {{
\t\t"get_irc_session": {{"success": true, "data": {{"username": "gobbler", "token": "tok-1", "host": "127.0.0.1", "port": {server.port}}}}},
\t\t"get_game_overview": {{"success": true, "data": {{"name": "Harbor"}}}},
\t\t"get_game_changelog": {{"success": true, "data": {{}}}},
\t\t"get_library": {{"success": true, "data": {{"library": []}}}},
\t}}
\tvar cert := X509Certificate.new()
\tvar cerr := cert.load("{cert_path.as_posix()}")
\tcheck(cerr == OK, "test cert loads")
\tirc.set_tls_options_for_tests(TLSOptions.client(cert, "127.0.0.1"))
\tvar chan: String = irc.game_channel(game_uid)
\tvar chat: Node = root.get_node("Shell").chat_window()
\tchat.open_game(game_uid)
\tcheck(chat_store.has(chat_store.key_game(game_uid)), "open_game keeps conv across initial sync_account")
\tcheck(chat_store.wanted_games().has(game_uid), "join_game keeps wanted_games across initial sync_account")

\t# 1. Wait for first connection to disconnect (server drops right after GAMEJOIN).
\tvar saw_up := false
\tvar saw_down := false
\tvar deadline := Time.get_ticks_msec() + 10000
\twhile Time.get_ticks_msec() < deadline:
\t\tawait process_frame
\t\tif irc.registered and not saw_up:
\t\t\tsaw_up = true
\t\tif saw_up and not irc.connected:
\t\t\tsaw_down = true
\t\t\tbreak
\tcheck(saw_up and saw_down, "IrcClient reached registered then detected mid-session socket kill")

\t# 2. Queue a message while disconnected.
\tvar qres: Dictionary = irc.send_message(chan, "queued-after-kill")
\tcheck(bool(qres.get("ok", false)) and bool(qres.get("queued", false)), "offline send queues in outbox")
\tcheck(irc.outbox_size() == 1, "outbox holds 1 message")

\t# 3. Wait for automatic reconnect, GAMEJOIN replay, and outbox flush.
\tvar flushed := false
\tvar deadline2 := Time.get_ticks_msec() + 15000
\twhile Time.get_ticks_msec() < deadline2:
\t\tawait process_frame
\t\tif irc.connected and irc.registered and irc.outbox_size() == 0:
\t\t\tflushed = true
\t\t\tbreak
\tcheck(flushed, "IrcClient reconnected and flushed outbox")
\t# 4. Also test real GAMEPART over TLS before signing out.
\tchat_store.close(chat_store.key_game(game_uid))
\tirc.part_game(game_uid)
\tfor _i in range(20):
\t\tawait process_frame
\tirc.sign_out()
\tsession._scripted = {{}}
\tsession.use_host_for_tests(null)
\tif _failed:
\t\tquit(1)
\t\treturn
\tprint("irc network kill ok")
\tquit(0)
""",
                encoding="utf-8",
            )
            runner = _runner_module()
            env = runner._isolated_env(tmp / "home")
            proc = subprocess.run(
                [str(editor), "--headless", "--path", str(ROOT), "--script", str(driver)],
                cwd=ROOT,
                env=env,
                capture_output=True,
                text=True,
                timeout=45,
                check=False,
            )
            output = (proc.stdout or "") + (proc.stderr or "")
            assert proc.returncode == 0, f"Godot TLS driver failed:\n{output}"
            assert "irc network kill ok" in output
            assert server.connections >= 2, f"expected reconnect, saw {server.connections} connections"
            assert server.joins.count("550e8400-e29b-41d4-a716-446655440077") >= 2, (
                f"expected GAMEJOIN replay after reconnect, saw {server.joins}"
            )
            expected_digest = hashlib.sha256(b"550e8400-e29b-41d4-a716-446655440077").hexdigest()[:16]
            assert server.privmsgs == [f"PRIVMSG #g{expected_digest} :queued-after-kill"], (
                f"expected exact 1 queued delivery after reconnect, got {server.privmsgs}"
            )
            assert server.parts == ["550e8400-e29b-41d4-a716-446655440077"], (
                f"expected GAMEPART over TLS, got {server.parts}"
            )
        finally:
            server.close()
