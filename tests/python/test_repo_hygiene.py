"""Keeps a public repo free of secrets and keeps the release notices in place."""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

SKIP_DIRS = {".git", ".godot", ".pytest_cache", "__pycache__", "export", "templates", "Output"}
SKIP_FILES = {".env"}  # local only, gitignored
BINARY_SUFFIXES = {".png", ".jpg", ".jpeg", ".ico", ".exe", ".pck", ".zip", ".woff", ".woff2", ".ttf", ".otf"}

SECRET_PATTERNS = {
    "GitHub OAuth token": re.compile(r"\bgho_[A-Za-z0-9]{30,}"),
    "GitHub personal token": re.compile(r"\bghp_[A-Za-z0-9]{30,}"),
    "GitHub fine-grained token": re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}"),
    "DigitalOcean Spaces access key": re.compile(r"\bDO[0-9A-Z]{18}\b"),
    "Private key block": re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----"),
    "PGP private key block": re.compile(r"-----BEGIN PGP PRIVATE " + r"KEY BLOCK-----"),
}
SELF = Path(__file__).resolve()


def _files():
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        parts = set(path.relative_to(ROOT).parts)
        if parts & SKIP_DIRS:
            continue
        if path.name in SKIP_FILES or path.suffix.lower() in BINARY_SUFFIXES:
            continue
        if path.resolve() == SELF:
            continue
        yield path


def test_no_secret_patterns_in_source():
    found = []
    for path in _files():
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except OSError:
            continue
        for label, pattern in SECRET_PATTERNS.items():
            if pattern.search(text):
                found.append(f"{label}: {path.relative_to(ROOT).as_posix()}")
    # Names only. Never print the matched value.
    assert not found, "secret-looking values in: " + ", ".join(sorted(found))


def test_env_example_has_no_values_and_no_unused_names():
    text = (ROOT / "env.example").read_text(encoding="utf-8")
    for line in text.splitlines():
        raw = line.strip()
        if not raw or raw.startswith("#") or "=" not in raw:
            continue
        name, value = raw.split("=", 1)
        assert value == "", f"env.example must not hold a value for {name}"
    for unused in ("DO_ACCESS_KEY", "DO_SECRET_KEY", "DO_SPACE_NAME", "DO_SPACE_REGION"):
        assert unused not in text


def test_gitignore_covers_local_and_build_files():
    text = (ROOT / ".gitignore").read_text(encoding="utf-8")
    for entry in (".env", ".pytest_cache/", "export/", "templates/"):
        assert entry in text


def test_license_notices_ship_with_both_installers():
    notices = ROOT / "packaging" / "notices"
    for name in ("NOTICE.txt", "ENGINE_LICENSE.txt", "ENGINE_COPYRIGHT.txt"):
        assert (notices / name).is_file(), name
    iss = (ROOT / "packaging" / "windows" / "blazium-games.iss").read_text(encoding="utf-8")
    nfpm = (ROOT / "packaging" / "linux" / "nfpm.yaml").read_text(encoding="utf-8")
    for name in ("NOTICE.txt", "ENGINE_LICENSE.txt", "ENGINE_COPYRIGHT.txt"):
        assert name in iss
        assert name in nfpm


def test_workflows_have_an_owner_review():
    owners = (ROOT / ".github" / "CODEOWNERS").read_text(encoding="utf-8")
    assert "/.github/" in owners
