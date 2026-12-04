"""A stand-in for the Blazium sign-in service, for failure-text checks that need a real launcher.

The module reads BLAZIUM_LOGIN_BASE (loopback only) in place of wss://login.blazium.online and talks
the same socket protocol: the client sends getid and then getlogin, and the service answers with
conn_id, login_url, and finally login_success or login_error. Each scenario here ends a sign-in in one
of the ways the launcher has to word for a person. Standard library only.

    python tests/python/mock_login_server.py --scenario abandoned --port 39555
    set BLAZIUM_LOGIN_BASE=ws://127.0.0.1:39555  and start the launcher.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import hashlib
import json
import struct
from typing import Awaitable, Callable

GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

# What each scenario sends after the client asks for a login link, as (delay seconds, message).
SCENARIOS: dict[str, dict] = {
    # The link is offered and nobody ever opens it: the launcher's own wait has to end it.
    "waiting": {"link": True, "then": []},
    # The service gives up on the session.
    "abandoned": {"link": True, "then": [(1.0, {"action": "login_error", "message": "Login session expired"})]},
    # The person said no, or the service refused the account.
    "refused": {"link": True, "then": [(1.0, {"action": "login_error", "message": "Access denied"})]},
    "slow_down": {"link": False, "then": [(0.2, {"action": "login_error", "message": "Please slow down"})]},
    "busy": {"link": False, "then": [(0.2, {"action": "login_error", "message": "Service busy"})]},
    # Accepts the socket and never answers: the module's 30 second connect timeout.
    "silent": {"link": False, "answer": False, "then": []},
    # Drops the socket right after the handshake.
    "reset": {"link": False, "answer": False, "drop": True, "then": []},
    # Signs the person in.
    "ok": {"link": True, "then": [(1.0, {"action": "login_success", "token": "mock.jwt.token", "uid": "mock-user-1", "display_name": "Mock Player"})]},
}


def accept_key(client_key: str) -> str:
    return base64.b64encode(hashlib.sha1((client_key + GUID).encode("ascii")).digest()).decode("ascii")


def handshake_response(request: bytes) -> bytes | None:
    """The 101 reply for a valid upgrade request, or None when it is not one."""
    head, _, _ = request.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    if not lines or not lines[0].startswith("GET "):
        return None
    headers = {}
    for line in lines[1:]:
        name, _, value = line.partition(":")
        headers[name.strip().lower()] = value.strip()
    key = headers.get("sec-websocket-key")
    if not key or headers.get("upgrade", "").lower() != "websocket":
        return None
    reply = [
        "HTTP/1.1 101 Switching Protocols",
        "Upgrade: websocket",
        "Connection: Upgrade",
        f"Sec-WebSocket-Accept: {accept_key(key)}",
    ]
    offered = [p.strip() for p in headers.get("sec-websocket-protocol", "").split(",") if p.strip()]
    if offered:
        reply.append(f"Sec-WebSocket-Protocol: {offered[0]}")
    return ("\r\n".join(reply) + "\r\n\r\n").encode("ascii")


def encode_frame(text: str, opcode: int = 0x1) -> bytes:
    payload = text.encode("utf-8")
    n = len(payload)
    if n < 126:
        head = struct.pack("!BB", 0x80 | opcode, n)
    elif n < 65536:
        head = struct.pack("!BBH", 0x80 | opcode, 126, n)
    else:
        head = struct.pack("!BBQ", 0x80 | opcode, 127, n)
    return head + payload


async def read_frame(reader: asyncio.StreamReader) -> tuple[int, bytes]:
    b1, b2 = await reader.readexactly(2)
    opcode = b1 & 0x0F
    n = b2 & 0x7F
    if n == 126:
        (n,) = struct.unpack("!H", await reader.readexactly(2))
    elif n == 127:
        (n,) = struct.unpack("!Q", await reader.readexactly(8))
    mask = await reader.readexactly(4) if b2 & 0x80 else b""
    data = await reader.readexactly(n)
    if mask:
        data = bytes(c ^ mask[i % 4] for i, c in enumerate(data))
    return opcode, data


def make_handler(scenario: str, log: Callable[[str], None]) -> Callable[[asyncio.StreamReader, asyncio.StreamWriter], Awaitable[None]]:
    plan = SCENARIOS[scenario]

    async def handle(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        try:
            request = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 10)
            reply = handshake_response(request)
            if reply is None:
                writer.write(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
                await writer.drain()
                return
            writer.write(reply)
            await writer.drain()
            log(f"{scenario}: client connected")
            if plan.get("drop"):
                return
            while True:
                opcode, data = await read_frame(reader)
                if opcode == 0x8:
                    return
                if opcode == 0x9:
                    writer.write(encode_frame(data.decode("utf-8", "replace"), 0xA))
                    await writer.drain()
                    continue
                if opcode != 0x1 or plan.get("answer") is False:
                    continue
                try:
                    action = json.loads(data.decode("utf-8")).get("action")
                except ValueError:
                    continue
                log(f"{scenario}: client sent {action}")
                if action == "getid":
                    writer.write(encode_frame(json.dumps({"action": "conn_id", "id": "mock-conn-1"})))
                elif action == "getlogin" and plan["link"]:
                    writer.write(
                        encode_frame(
                            json.dumps(
                                {
                                    "action": "login_url",
                                    "login_url": "http://127.0.0.1/mock-login",
                                    "user_code": "MOCK-1234",
                                    "verification_url": "http://127.0.0.1/mock-verify",
                                    "expires_in": 600,
                                }
                            )
                        )
                    )
                await writer.drain()
                if action == "getlogin":
                    for delay, message in plan["then"]:
                        await asyncio.sleep(delay)
                        writer.write(encode_frame(json.dumps(message)))
                        await writer.drain()
        except (asyncio.IncompleteReadError, asyncio.TimeoutError, ConnectionError):
            pass
        finally:
            writer.close()

    return handle


async def serve(scenario: str, port: int, log: Callable[[str], None] = print) -> asyncio.AbstractServer:
    return await asyncio.start_server(make_handler(scenario, log), "127.0.0.1", port)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--scenario", choices=sorted(SCENARIOS), required=True)
    parser.add_argument("--port", type=int, default=39555)
    args = parser.parse_args()

    async def run() -> None:
        server = await serve(args.scenario, args.port)
        print(f"mock login service: {args.scenario} on ws://127.0.0.1:{args.port}", flush=True)
        async with server:
            await server.serve_forever()

    try:
        asyncio.run(run())
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
