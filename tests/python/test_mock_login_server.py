"""The mock sign-in service speaks the protocol the module expects."""

from __future__ import annotations

import asyncio
import base64
import json
import os
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import mock_login_server as mock  # noqa: E402


def masked_frame(text: str) -> bytes:
    payload = text.encode("utf-8")
    key = os.urandom(4)
    body = bytes(c ^ key[i % 4] for i, c in enumerate(payload))
    return struct.pack("!BB", 0x81, 0x80 | len(payload)) + key + body


async def talk(scenario: str, sends: list[str], want: int, wait: float = 3.0) -> list[dict]:
    server = await mock.serve(scenario, 0, log=lambda _msg: None)
    port = server.sockets[0].getsockname()[1]
    reader, writer = await asyncio.open_connection("127.0.0.1", port)
    key = base64.b64encode(os.urandom(16)).decode()
    writer.write(
        (
            f"GET /api/v1/connect HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\n"
            f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n"
            "Sec-WebSocket-Protocol: blazium\r\n\r\n"
        ).encode()
    )
    head = await reader.readuntil(b"\r\n\r\n")
    assert b"101 Switching Protocols" in head
    assert mock.accept_key(key).encode() in head
    assert b"Sec-WebSocket-Protocol: blazium" in head
    got: list[dict] = []
    try:
        for text in sends:
            writer.write(masked_frame(json.dumps({"action": text})))
            await writer.drain()
            await asyncio.sleep(0.05)
        while len(got) < want:
            opcode, data = await asyncio.wait_for(mock.read_frame(reader), wait)
            if opcode == 0x1:
                got.append(json.loads(data))
    except (asyncio.TimeoutError, asyncio.IncompleteReadError):
        pass
    finally:
        writer.close()
        server.close()
        await server.wait_closed()
    return got


def run(coro):
    return asyncio.run(coro)


def test_accept_key_matches_rfc_example() -> None:
    assert mock.accept_key("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="


def test_non_upgrade_request_is_refused() -> None:
    assert mock.handshake_response(b"GET / HTTP/1.1\r\nHost: x\r\n\r\n") is None
    assert mock.handshake_response(b"POST / HTTP/1.1\r\n\r\n") is None


def test_waiting_offers_a_link_and_never_finishes() -> None:
    got = run(talk("waiting", ["getid", "getlogin"], 3, wait=1.5))
    assert [m["action"] for m in got] == ["conn_id", "login_url"]
    assert got[1]["user_code"] == "MOCK-1234"


def test_abandoned_ends_with_a_login_error() -> None:
    got = run(talk("abandoned", ["getid", "getlogin"], 3))
    assert got[-1]["action"] == "login_error"


def test_refused_ends_with_a_login_error() -> None:
    got = run(talk("refused", ["getid", "getlogin"], 3))
    assert got[-1] == {"action": "login_error", "message": "Access denied"}


def test_rate_limit_and_busy_answer_without_a_link() -> None:
    for name, text in (("slow_down", "Please slow down"), ("busy", "Service busy")):
        got = run(talk(name, ["getid", "getlogin"], 2))
        assert [m["action"] for m in got] == ["conn_id", "login_error"], name
        assert got[-1]["message"] == text


def test_silent_never_answers() -> None:
    assert run(talk("silent", ["getid", "getlogin"], 1, wait=1.0)) == []


def test_reset_drops_the_socket() -> None:
    assert run(talk("reset", ["getid"], 1, wait=1.0)) == []


def test_ok_signs_the_person_in() -> None:
    got = run(talk("ok", ["getid", "getlogin"], 3))
    assert got[-1]["action"] == "login_success"
    assert got[-1]["token"]
