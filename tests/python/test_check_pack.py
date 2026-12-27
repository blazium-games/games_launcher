from __future__ import annotations

import struct
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "ci"))

import check_pack  # noqa: E402


def _pack(names: list[str], flags: int = 0) -> bytes:
    out = b"GDPC" + struct.pack("<5I", 2, 4, 3, 2, flags) + struct.pack("<Q", 0) + b"\0" * 64
    out += struct.pack("<I", len(names))
    for name in names:
        raw = name.encode()
        raw += b"\0" * (-len(raw) % 4)
        out += struct.pack("<I", len(raw)) + raw + struct.pack("<QQ", 0, 0) + b"\0" * 16 + struct.pack("<I", 0)
    return out


def _pack_4(names: list[str]) -> bytes:
    """The layout of Blazium 4.8: the header names the place of the list, which follows the files."""
    head, rest = _pack(names)[:32], _pack(names)[96:]
    files = b"content of the files"
    return head[:4] + struct.pack("<I", 4) + head[8:] + struct.pack("<Q", 96 + len(files)) + b"\0" * 56 + files + rest


def _project(tmp_path: Path) -> Path:
    (tmp_path / "scripts").mkdir()
    (tmp_path / "scenes").mkdir()
    (tmp_path / "project.godot").write_text('run/main_scene="res://scenes/a.tscn"\n', encoding="utf-8")
    (tmp_path / "scenes" / "a.tscn").write_text('[ext_resource type="Script" path="res://scripts/a.gd" id="1"]\n', encoding="utf-8")
    (tmp_path / "scripts" / "a.gd").write_text(
        'const MARK := "res://assets/mark.svg"\nvar s = load("res://assets/s.png")\n# "res://not/used.svg"\n', encoding="utf-8"
    )
    return tmp_path


GOOD = ["res://scenes/a.tscn.remap", "scripts/a.gd", "assets/mark.svg", "assets/s.png.import"]


def test_reads_a_pack_alone_and_inside_a_program():
    pack = _pack(GOOD)
    want = {"scenes/a.tscn.remap", "scripts/a.gd", "assets/mark.svg", "assets/s.png.import"}
    assert check_pack.pack_files(pack) == want
    program = b"MZ program" + pack
    assert check_pack.pack_files(program + struct.pack("<Q", len(pack)) + b"GDPC") == want


def test_reads_the_pack_of_blazium_4_8():
    pack = _pack_4(GOOD)
    assert check_pack.pack_files(pack) == check_pack.pack_files(_pack(GOOD))
    assert check_pack.pack_files(b"MZ program" + pack + struct.pack("<Q", len(pack)) + b"GDPC") == check_pack.pack_files(_pack(GOOD))


@pytest.mark.parametrize("data", [b"MZ no pack here", _pack([]), _pack(GOOD, flags=1), b"x" + struct.pack("<Q", 999) + b"GDPC"])
def test_refuses_what_it_cannot_read(data):
    with pytest.raises(SystemExit):
        check_pack.pack_files(data)


def test_complete_pack_passes(tmp_path):
    assert check_pack.missing(check_pack.pack_files(_pack(GOOD)), _project(tmp_path)) == []


def test_converted_copy_is_not_enough_for_a_file_the_code_reads(tmp_path):
    names = check_pack.pack_files(_pack(["scenes/a.tscn.remap", "scripts/a.gd", "assets/mark.svg.import", "assets/s.png.import"]))
    problems = check_pack.missing(names, _project(tmp_path))
    assert len(problems) == 1 and "scripts/a.gd:1" in problems[0] and "keep" in problems[0]


def test_missing_file_is_named(tmp_path):
    names = check_pack.pack_files(_pack(["scenes/a.tscn.remap", "scripts/a.gd", "assets/mark.svg"]))
    assert check_pack.missing(names, _project(tmp_path)) == ["scripts/a.gd:2: assets/s.png is not in the pack"]


def test_logo_and_fonts_are_packed_as_they_are():
    for path, raw, _where in check_pack.references():
        if raw and Path(path).suffix in {".svg", ".ttf"}:
            assert 'importer="keep"' in (ROOT / f"{path}.import").read_text(encoding="utf-8")
