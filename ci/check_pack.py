#!/usr/bin/env python3
"""Fail when a file that the launcher loads is missing in the exported pack.

    ci/check_pack.py FILE     FILE is a .pck or an exported launcher with the pack inside

The export replaces an imported file (picture, font) with a converted copy. load() finds the copy.
FileAccess does not: it returns nothing, and the launcher runs without its logo and its font. A file
that the code reads itself needs a FILE.import next to it with importer="keep".
"""
from __future__ import annotations

import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAGIC = b"GDPC"
LITERAL = re.compile(r"\"\*?res://([^\"]+)\"")
# The engine resolves these through the converted copy.
LOADS = re.compile(r"\b(?:pre)?load\(\s*\"res://[^\"]+\"|^\[ext_resource |^\w+=\"\*res://|^run/main_scene=")
# Left out of the export on purpose. The launcher only asks for them in the layout preview.
DEV_ONLY = {"scripts/ui_preview_data.gd", "scripts/ui_shots.gd"}


def pack_files(data: bytes) -> set[str]:
    """Return the paths in a pack, without res://."""
    start = 0
    if data[:4] != MAGIC:
        if data[-4:] != MAGIC:
            raise SystemExit("no pack in this file")
        size = struct.unpack("<Q", data[-12:-4])[0]
        start = len(data) - 12 - size
    if start < 0 or data[start : start + 4] != MAGIC:
        raise SystemExit("the pack in this file is damaged")
    version, _major, _minor, _patch, flags = struct.unpack_from("<5I", data, start + 4)
    # Version 2 is Godot 4.3, version 4 is Blazium 4.8.
    if version not in (2, 3, 4) or flags & 1:
        raise SystemExit(f"cannot read this pack (version {version}, flags {flags})")
    at = start + 4 + 20 + 8 + 64
    if version > 2:
        # The list of files is at the end. The header says where.
        at = start + struct.unpack_from("<Q", data, start + 4 + 20 + 8)[0]
    count = struct.unpack_from("<I", data, at)[0]
    at += 4
    names = set()
    for _ in range(count):
        length = struct.unpack_from("<I", data, at)[0]
        at += 4
        names.add(data[at : at + length].rstrip(b"\0").decode("utf-8").removeprefix("res://"))
        at += length + 8 + 8 + 16 + 4
    if not names:
        raise SystemExit("the pack is empty")
    return names


def references(root: Path = ROOT) -> list[tuple[str, bool, str]]:
    """Return (path, read as it is, where) for every res:// file named in the code."""
    found = []
    files = [root / "project.godot", *sorted(root.glob("scripts/*.gd")), *sorted(root.glob("scenes/*.tscn"))]
    for file in files:
        name = file.relative_to(root).as_posix()
        if name in DEV_ONLY:
            continue
        for number, line in enumerate(file.read_text(encoding="utf-8").splitlines(), 1):
            if line.lstrip().startswith(("#", ";")):
                continue
            for path in LITERAL.findall(line):
                if path not in DEV_ONLY and Path(path).suffix:
                    found.append((path, not LOADS.search(line), f"{name}:{number}"))
    return found


def missing(names: set[str], root: Path = ROOT) -> list[str]:
    problems = []
    for path, raw, where in references(root):
        if path in names:
            continue
        converted = {path + ".remap", path + ".import"} & names
        if not converted:
            problems.append(f"{where}: {path} is not in the pack")
        elif raw and not path.endswith((".gd", ".tscn")):
            problems.append(f"{where}: the pack has only a converted copy of {path}. Add {path}.import with importer=\"keep\"")
    return problems


def main(argv: list[str]) -> int:
    if len(argv) != 1:
        raise SystemExit(__doc__)
    names = pack_files(Path(argv[0]).read_bytes())
    problems = missing(names)
    for problem in problems:
        print(problem, file=sys.stderr)
    if not problems:
        print(f"every file the launcher loads is in the pack ({len(names)} files)")
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
