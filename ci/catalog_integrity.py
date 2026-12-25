"""Fail-closed checks for catalog downloads.

The sha256 and the URL travel in the same manifest, so an empty hash, an
off-host URL, a downgrade, or an unsigned Windows binary is rejected. A Linux
binary must carry a detached OpenPGP signature that verifies under
PINNED_LINUX_PUBKEY.
"""

from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

# Games CDN: the launcher catalog, the BlaziumLauncher installer, and chauffeur.
# Engine CDN: BlaziumHub, blazium-cli, and crash_reporter. Both are Blazium-owned.
ALLOWED_HOSTS = frozenset({"cdn.blazium.online", "cdn.blazium.app"})
# PowerShell -like (used below and in packaging/windows/select_hub.ps1) ignores case, so this
# matches "Divine Games, Inc." as well. The SDK's blazium_signer_is_blazium() ignores ASCII
# case too. Pin the exact spelling here once the code-signing certificate subject is confirmed.
PUBLISHER_SUBJECT = 'CN="Divine Games, inc."'
MAX_SIGNATURE_BYTES = 64 * 1024

# ASCII-armored OpenPGP public key that signs the Linux blazium-cli and
# crash_reporter builds on cdn.blazium.app. It must live here, never in the
# catalog or on the CDN. Primary: 51225FA529ADD3098CE3C28C293B6FE25711B28E,
# signing subkey: BD2697AC726FFEB5A761D066ECB5E6ECFCE511AD (Blazium Games, randolph@divine.games).
# It expires on January 7, 2029. Replace this copy when the key is extended.
PINNED_LINUX_PUBKEY = """\
-----BEGIN PGP PUBLIC KEY BLOCK-----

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
bfgTysHIw5ftZpqF435wDJH5TZVsFjM=
=xG/O
-----END PGP PUBLIC KEY BLOCK-----
"""


class IntegrityError(Exception):
    """A catalog download failed a check that must not be skipped."""


class _PinnedRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):  # noqa: ANN001
        if not pinned_url(newurl):
            raise IntegrityError("redirect left the pinned host")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def pinned_url(url: str) -> bool:
    raw = (url or "").strip()
    if not raw or any(ch in raw for ch in ("\r", "\n", "\x00")):
        return False
    parsed = urllib.parse.urlparse(raw)
    if parsed.scheme != "https":
        return False
    if parsed.username or parsed.password:
        return False
    host = (parsed.hostname or "").rstrip(".").lower()
    if host not in ALLOWED_HOSTS:
        return False
    if parsed.port not in (None, 443):
        return False
    return True


def _version_parts(text: str) -> tuple[int, ...] | None:
    raw = (text or "").strip()
    if raw[:1].lower() == "v" and len(raw) > 1 and raw[1].isdigit():
        raw = raw[1:]
    core = raw.split("-", 1)[0].split("+", 1)[0]
    if not core:
        return None
    parts: list[int] = []
    for piece in core.split("."):
        if not piece.isdigit():
            return None
        parts.append(int(piece))
    if not parts:
        return None
    return tuple(parts)


def version_cmp(left: str, right: str) -> int:
    a = _version_parts(left)
    b = _version_parts(right)
    if a is None or b is None:
        raise IntegrityError("version is not comparable")
    width = max(len(a), len(b))
    a = a + (0,) * (width - len(a))
    b = b + (0,) * (width - len(b))
    if a < b:
        return -1
    if a > b:
        return 1
    return 0


def _sha256_hex(value: str) -> str:
    text = (value or "").strip().lower()
    if text.startswith("sha256:"):
        text = text[7:].strip()
    if len(text) != 64 or any(ch not in "0123456789abcdef" for ch in text):
        return ""
    return text


def validate_entry(download: dict, version: str, floor: str = "") -> str:
    """Return the required sha256, or raise IntegrityError before any write."""
    if not isinstance(download, dict):
        raise IntegrityError("download entry is missing")
    if not pinned_url(str(download.get("download_url") or "")):
        raise IntegrityError("download_url is not on the pinned host")
    sha = _sha256_hex(str(download.get("sha256") or ""))
    if not sha:
        raise IntegrityError("sha256 is missing")
    if _version_parts(version) is None:
        raise IntegrityError("version is not comparable")
    if floor:
        if version_cmp(version, floor) < 0:
            raise IntegrityError("refusing a downgrade")
    return sha


def read_version_file(path: Path) -> str:
    if not path.is_file():
        return ""
    return path.read_text(encoding="utf-8").strip()


def read_url(url: str, timeout: int = 180, limit: int = 0) -> bytes:
    if not pinned_url(url):
        raise IntegrityError("download_url is not on the pinned host")
    opener = urllib.request.build_opener(_PinnedRedirect)
    req = urllib.request.Request(
        url,
        headers={"Cache-Control": "no-cache", "Pragma": "no-cache"},
    )
    try:
        with opener.open(req, timeout=timeout) as resp:
            if limit <= 0:
                return resp.read()
            body = resp.read(limit + 1)
            if len(body) > limit:
                raise IntegrityError("response is larger than allowed")
            return body
    except IntegrityError:
        raise
    except urllib.error.URLError as exc:
        if isinstance(exc.reason, IntegrityError):
            raise exc.reason from exc
        raise


def pe_has_authenticode(data: bytes) -> bool:
    """True when the PE certificate table points at a non-empty blob."""
    if len(data) < 0x40 or not data.startswith(b"MZ"):
        return False
    e_lfanew = int.from_bytes(data[0x3C:0x40], "little")
    if e_lfanew <= 0 or e_lfanew + 24 > len(data):
        return False
    if data[e_lfanew : e_lfanew + 4] != b"PE\x00\x00":
        return False
    opt = e_lfanew + 24
    magic = int.from_bytes(data[opt : opt + 2], "little")
    if magic == 0x20B:
        number_at = opt + 108
        dirs_at = opt + 112
    elif magic == 0x10B:
        number_at = opt + 92
        dirs_at = opt + 96
    else:
        return False
    if number_at + 4 > len(data):
        return False
    count = int.from_bytes(data[number_at : number_at + 4], "little")
    if count <= 4:
        return False
    entry = dirs_at + 4 * 8
    if entry + 8 > len(data):
        return False
    offset = int.from_bytes(data[entry : entry + 4], "little")
    size = int.from_bytes(data[entry + 4 : entry + 8], "little")
    if offset <= 0 or size <= 0:
        return False
    return offset + size <= len(data)


def authenticode_publisher_ok(data: bytes) -> bool:
    """Windows-only publisher check. Other platforms use the certificate table."""
    if os.name != "nt":
        return pe_has_authenticode(data)
    handle = tempfile.NamedTemporaryFile(prefix="blazium-sign-", suffix=".exe", delete=False)
    path = handle.name
    try:
        handle.write(data)
        handle.close()
        script = (
            "$ErrorActionPreference = 'Stop'; "
            "$sig = Get-AuthenticodeSignature -LiteralPath $env:BLAZIUM_CHECK_FILE; "
            "if ($sig.Status -ne 'Valid') { exit 1 }; "
            "$subject = ''; "
            "if ($sig.SignerCertificate) { $subject = [string]$sig.SignerCertificate.Subject }; "
            "if ($subject -notlike '*"
            + PUBLISHER_SUBJECT
            + "*') { exit 1 }; "
            "exit 0"
        )
        env = os.environ.copy()
        env["BLAZIUM_CHECK_FILE"] = path
        proc = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        return proc.returncode == 0
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


def _gpg(home: str, args: list[str], timeout: int = 120) -> subprocess.CompletedProcess:
    exe = shutil.which("gpg")
    if not exe:
        raise IntegrityError("gpg is required to verify the Linux signature")
    env = os.environ.copy()
    env["GNUPGHOME"] = home
    env["LC_ALL"] = "C"
    try:
        return subprocess.run(
            [
                exe,
                "--homedir",
                home,
                "--batch",
                "--no-tty",
                "--no-options",
                "--no-auto-key-locate",
                "--no-auto-key-retrieve",
                *args,
            ],
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise IntegrityError("gpg could not run") from exc


def _fingerprints(colons: bytes) -> set[str]:
    found: set[str] = set()
    for line in colons.decode("utf-8", "replace").splitlines():
        fields = line.split(":")
        if fields[0] == "fpr" and len(fields) > 9 and fields[9]:
            found.add(fields[9].upper())
    return found


def verify_detached_signature(data: bytes, signature: bytes, armored_key: str) -> None:
    """Raise unless ``signature`` is a good signature of ``data`` by ``armored_key``."""
    key = (armored_key or "").strip()
    if not key:
        raise IntegrityError("no pinned Linux signing key")
    if not signature:
        raise IntegrityError("detached signature is empty")
    home = tempfile.mkdtemp(prefix="blazium-gpg-")
    try:
        os.chmod(home, 0o700)
        key_path = os.path.join(home, "pinned.asc")
        data_path = os.path.join(home, "payload")
        sig_path = os.path.join(home, "payload.sig")
        with open(key_path, "w", encoding="ascii") as handle:
            handle.write(key + "\n")
        imported = _gpg(home, ["--import", key_path])
        if imported.returncode != 0:
            raise IntegrityError("pinned Linux signing key could not be imported")
        listed = _gpg(home, ["--with-colons", "--fingerprint", "--fingerprint", "--list-keys"])
        trusted = _fingerprints(listed.stdout)
        if listed.returncode != 0 or not trusted:
            raise IntegrityError("pinned Linux signing key has no fingerprint")
        with open(data_path, "wb") as handle:
            handle.write(data)
        with open(sig_path, "wb") as handle:
            handle.write(signature)
        proc = _gpg(home, ["--status-fd", "1", "--verify", sig_path, data_path])
        good = False
        signers: set[str] = set()
        for line in proc.stdout.decode("utf-8", "replace").splitlines():
            parts = line.split()
            if len(parts) < 2 or parts[0] != "[GNUPG:]":
                continue
            status = parts[1]
            if status in ("BADSIG", "ERRSIG", "EXPSIG", "EXPKEYSIG", "REVKEYSIG", "NO_PUBKEY", "NODATA"):
                raise IntegrityError("detached signature does not verify under the pinned key")
            if status == "GOODSIG":
                good = True
            elif status == "VALIDSIG" and len(parts) >= 3:
                signers.add(parts[2].upper())
                if len(parts) >= 12:
                    signers.add(parts[11].upper())
        if proc.returncode != 0 or not good or not signers:
            raise IntegrityError("detached signature does not verify under the pinned key")
        if not signers <= trusted:
            raise IntegrityError("detached signature is from a key other than the pinned key")
    finally:
        shutil.rmtree(home, ignore_errors=True)


def finalize_bytes(download: dict, sha: str, data: bytes) -> None:
    got = hashlib.sha256(data).hexdigest()
    if got != _sha256_hex(sha):
        raise IntegrityError("sha256 mismatch")
    if data.startswith(b"MZ"):
        if not pe_has_authenticode(data):
            raise IntegrityError("Authenticode certificate is missing")
        if os.name == "nt" and not authenticode_publisher_ok(data):
            raise IntegrityError("Authenticode publisher is not trusted")
        return
    if data.startswith(b"\x7fELF"):
        sig_url = str(download.get("sig_url") or "")
        if not pinned_url(sig_url):
            raise IntegrityError("detached signature is missing or not on the pinned host")
        if not PINNED_LINUX_PUBKEY.strip():
            raise IntegrityError("no pinned Linux signing key")
        signature = read_url(sig_url, timeout=60, limit=MAX_SIGNATURE_BYTES)
        verify_detached_signature(data, signature, PINNED_LINUX_PUBKEY)
        return
    raise IntegrityError("download is not a signed PE or ELF")
