#!/usr/bin/env python3
"""Semantic version for the launcher, derived from git.

VERSION_BASE holds MAJOR.MINOR. The patch is the number of commits on HEAD since the commit
that last changed VERSION_BASE, so every push to main gets a higher version and nothing has to
be committed back. To start a new minor or major, edit VERSION_BASE: the patch restarts at 0.

    ci/version.py compute [--github-output]   print MAJOR.MINOR.PATCH (and write version= for Actions)
    ci/version.py stamp VERSION               write VERSION into project.godot
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE_FILE = ROOT / "VERSION_BASE"
SEMVER = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
BASE = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")


def read_base(path: Path = BASE_FILE) -> str:
    text = path.read_text(encoding="utf-8").strip()
    if not BASE.match(text):
        raise SystemExit(f"{path.name} must hold MAJOR.MINOR, got {text!r}")
    return text


def _git(*args: str, cwd: Path = ROOT) -> str:
    done = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if done.returncode != 0:
        raise SystemExit(f"git {' '.join(args)} failed: {done.stderr.strip()}")
    return done.stdout.strip()


def patch_count(cwd: Path = ROOT) -> int:
    if _git("rev-parse", "--is-shallow-repository", cwd=cwd) == "true":
        raise SystemExit("the repository is shallow; check out with fetch-depth: 0 so commits can be counted")
    anchor = _git("log", "-1", "--format=%H", "--", BASE_FILE.name, cwd=cwd)
    if not anchor:
        return int(_git("rev-list", "--count", "HEAD", cwd=cwd))
    return int(_git("rev-list", "--count", f"{anchor}..HEAD", cwd=cwd))


def compute(cwd: Path = ROOT, base_file: Path = BASE_FILE) -> str:
    return f"{read_base(base_file)}.{patch_count(cwd)}"


def stamp(version: str, project: Path | None = None) -> None:
    if not SEMVER.match(version):
        raise SystemExit(f"{version!r} is not MAJOR.MINOR.PATCH")
    path = project or ROOT / "project.godot"
    text = path.read_text(encoding="utf-8")
    for key in ("config/version", "crash_reporter/app_version", "crash_reporter/build_id"):
        text, n = re.subn(rf'(?m)^({re.escape(key)}=)".*"$', rf'\g<1>"{version}"', text)
        if n != 1:
            raise SystemExit(f"{path.name}: expected one {key} line, found {n}")
    path.write_text(text, encoding="utf-8", newline="")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("compute")
    c.add_argument("--github-output", action="store_true")
    s = sub.add_parser("stamp")
    s.add_argument("version")
    args = ap.parse_args(argv)
    if args.cmd == "compute":
        version = compute()
        print(version)
        if args.github_output:
            out = os.environ.get("GITHUB_OUTPUT")
            if not out:
                raise SystemExit("GITHUB_OUTPUT is not set")
            with open(out, "a", encoding="utf-8") as fh:
                fh.write(f"version={version}\n")
        return 0
    stamp(args.version)
    print(f"stamped {args.version}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
