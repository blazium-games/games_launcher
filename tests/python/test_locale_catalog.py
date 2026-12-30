"""The launcher catalog covers every shipped language and every UI string.

These checks run without the Blazium editor. They parse the CSV the same way
scripts/locale.gd does, and they fail when a new formatted string has no row.
"""

from __future__ import annotations

import re
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
CSV_PATH = ROOT / "localizations" / "messages.csv"
SCRIPTS = ROOT / "scripts"
LANGS = [
    "en",
    "ja",
    "zh_CN",
    "ko",
    "ru",
    "uk",
    "es_MX",
    "es_ES",
    "pt_BR",
    "de",
    "fr",
    "pl",
    "zh_TW",
    "vi",
    "tl",
]
HEADER = ["key", *LANGS]
FONTS = [
    "localizations/fonts/NotoSans-latin.ttf",
    "localizations/fonts/NotoSans-ja.ttf",
    "localizations/fonts/NotoSans-ko.ttf",
    "localizations/fonts/NotoSans-zh_CN.ttf",
    "localizations/fonts/NotoSans-zh_TW.ttf",
]
SKIP_SCRIPTS = {"ui_preview_data.gd", "ui_shots.gd"}
# Shown as themselves. Cataloging a translation would rename the control or the product.
NOT_KEYS = {
    "Blazium Games",
    "English",
    "cli missing: ",
    "dial tcp",
    "failed to parse JSON",
    "unknown flag",
}
KEEP_TOKENS = (
    "BlaziumLauncher",
    "blazium-cli",
    "blazium.games",
    "SHA-256",
    "AppImage",
    ".deb",
    "macOS",
    "Android",
    "Windows",
    "Linux",
    "PATH",
    "Blazium",
)
SYSTEM = {
    "ja": "システム",
    "zh_CN": "跟随系统",
    "ko": "시스템",
    "ru": "Система",
    "uk": "Система",
    "es_MX": "Sistema",
    "es_ES": "Sistema",
    "pt_BR": "Sistema",
    "de": "System",
    "fr": "Système",
    "pl": "Systemowy",
    "zh_TW": "跟隨系統",
    "vi": "Hệ thống",
    "tl": "Sistema",
}
PLACEHOLDER = re.compile(r"\{(\d+)\}")


def _unescape(body: str) -> str:
    out: list[str] = []
    index = 0
    while index < len(body):
        if body[index] == "\\" and index + 1 < len(body):
            escaped = body[index + 1]
            out.append({"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}.get(escaped, escaped))
            index += 2
        else:
            out.append(body[index])
            index += 1
    return "".join(out)


def _read_string(text: str, index: int) -> tuple[str, int]:
    """Read a GDScript double-quoted string that starts at index."""
    assert text[index] == '"'
    index += 1
    chars: list[str] = []
    while index < len(text):
        if text[index] == "\\" and index + 1 < len(text):
            escaped = text[index + 1]
            chars.append({"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}.get(escaped, escaped))
            index += 2
            continue
        if text[index] == '"':
            return "".join(chars), index + 1
        chars.append(text[index])
        index += 1
    raise AssertionError("unterminated string")


def _skip_trivia(text: str, index: int) -> int:
    length = len(text)
    while index < length:
        if text[index] in " \t\r\n":
            index += 1
            continue
        if text[index] == "#":
            newline = text.find("\n", index)
            index = length if newline < 0 else newline + 1
            continue
        break
    return index


def parse_catalog(raw: str) -> tuple[list[str], list[list[str]]]:
    """The CSV reader in scripts/locale.gd. Rows keep duplicate keys visible."""
    raw = raw.removeprefix("\ufeff")
    grid: list[list[str]] = []
    row: list[str] = []
    cell: list[str] = []
    quoted = False
    index = 0
    while index < len(raw):
        ch = raw[index]
        if quoted:
            if ch == '"':
                if index + 1 < len(raw) and raw[index + 1] == '"':
                    cell.append('"')
                    index += 1
                else:
                    quoted = False
            else:
                cell.append(ch)
        elif ch == '"':
            quoted = True
        elif ch == ",":
            row.append("".join(cell))
            cell = []
        elif ch == "\n":
            row.append("".join(cell))
            cell = []
            if len(row) > 1 or (len(row) == 1 and row[0] != ""):
                grid.append(row)
            row = []
        elif ch != "\r":
            cell.append(ch)
        index += 1
    if cell or row:
        row.append("".join(cell))
        if len(row) > 1 or (len(row) == 1 and row[0] != ""):
            grid.append(row)
    if not grid:
        return [], []
    return grid[0], grid[1:]


def load_rows() -> dict[str, dict[str, str]]:
    header, grid = parse_catalog(CSV_PATH.read_text(encoding="utf-8"))
    assert header == HEADER, header
    rows: dict[str, dict[str, str]] = {}
    seen: set[str] = set()
    duplicates: list[str] = []
    for line in grid:
        key = line[0]
        if key in seen:
            duplicates.append(key)
        seen.add(key)
        entry = {}
        for column, name in enumerate(header):
            entry[name] = line[column] if column < len(line) else ""
        rows[key] = entry
    assert duplicates == [], duplicates[:8]
    return rows


def _script_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def _locale_strings() -> set[str]:
    """Templates passed as string literals to Locale.say, render, text, glue, and _say."""
    found: set[str] = set()
    consts: dict[str, dict[str, str]] = {}
    const_re = re.compile(r"(?m)^[ \t]*const[ \t]+([A-Z][A-Z0-9_]*)[ \t]*:=[ \t]*\"((?:\\.|[^\"\\])*)\"")
    for path in sorted(SCRIPTS.glob("*.gd")):
        text = _script_text(path)
        for match in const_re.finditer(text):
            consts.setdefault(path.name, {})[match.group(1)] = _unescape(match.group(2))
        index = 0
        while index < len(text):
            if text[index] == "#":
                newline = text.find("\n", index)
                index = len(text) if newline < 0 else newline + 1
                continue
            if text[index] == '"':
                _, index = _read_string(text, index)
                continue
            # store_info.gd calls _say() because a preloaded script cannot name the Locale autoload.
            bare = index > 0 and (text[index - 1].isalnum() or text[index - 1] == "_")
            if text.startswith("Locale.", index) or (text.startswith("_say", index) and not bare):
                if text.startswith("_say", index):
                    name_at = index
                    matched = re.match(r"_say\s*\(", text[name_at:])
                    kind = "say" if matched else ""
                else:
                    name_at = index + len("Locale.")
                    matched = re.match(r"(say|render|text|glue)\s*\(", text[name_at:])
                    kind = matched.group(1) if matched else ""
                if matched:
                    paren = name_at + matched.end() - 1
                    if kind == "glue":
                        found.update(_glue_literals(text, paren, consts.get(path.name, {})))
                    else:
                        cursor = _skip_trivia(text, paren + 1)
                        if cursor < len(text) and text[cursor] == '"':
                            literal, _ = _read_string(text, cursor)
                            if literal.strip() != "":
                                found.add(literal)
                    index = paren + 1
                    continue
            index += 1
    return found


def _glue_literals(text: str, paren: int, consts: dict[str, str]) -> set[str]:
    found: set[str] = set()
    depth = 1
    brackets = 0
    index = paren + 1
    slice_start = index
    while index < len(text) and depth:
        if text[index] == "#":
            newline = text.find("\n", index)
            index = len(text) if newline < 0 else newline + 1
            continue
        if text[index] == '"':
            literal, index = _read_string(text, index)
            if depth == 1 and brackets >= 1 and literal.strip() != "":
                found.add(literal)
            continue
        if text[index] == "(":
            depth += 1
        elif text[index] == ")":
            depth -= 1
        elif text[index] == "[":
            brackets += 1
        elif text[index] == "]":
            brackets -= 1
        index += 1
    body = text[slice_start:index]
    for name, value in consts.items():
        if re.search(rf"\b{name}\b", body) and " " in value and not value.startswith(("http://", "https://", "res://", "user://")):
            found.add(value)
    return found


def _assigned_ui_strings() -> set[str]:
    patterns = [
        re.compile(r"(?:\.text|\.placeholder_text|\.tooltip_text|\.dialog_text|\.ok_button_text)\s*=\s*\"((?:\\.|[^\"\\])*)\""),
        re.compile(r"Brand\.(?:button|label|status_pill)\(\s*\"((?:\\.|[^\"\\])*)\""),
        re.compile(r"\b(?:_note|_press|_action|_set_title)\(\s*\"((?:\\.|[^\"\\])*)\""),
        re.compile(r"\badd_item\(\s*\"((?:\\.|[^\"\\])*)\""),
        re.compile(r"Confirm\.ask\(\s*\"(?:\\.|[^\"\\])*\"\s*,\s*\"((?:\\.|[^\"\\])*)\""),
    ]
    found: set[str] = set()
    for path in sorted(SCRIPTS.glob("*.gd")):
        if path.name in SKIP_SCRIPTS:
            continue
        kept_lines = []
        for line in _script_text(path).splitlines():
            if line.lstrip().startswith("#"):
                continue
            kept_lines.append(line)
        source = "\n".join(kept_lines)
        for pattern in patterns:
            for match in pattern.finditer(source):
                literal = _unescape(match.group(1))
                if not literal or literal in NOT_KEYS:
                    continue
                if "%s" in literal or "%d" in literal:
                    continue
                if literal.startswith(("res://", "user://", "http://", "https://")):
                    continue
                found.add(literal)
    found.update({"Donate?", "Loading...", "username"})
    return found


def test_catalog_has_every_language_and_no_blank_cells():
    rows = load_rows()
    assert rows, "messages.csv has no strings"
    for key, entry in rows.items():
        assert entry["en"] == key, key
        assert entry["key"] == key
        for lang in LANGS:
            value = entry[lang]
            assert value != "", f"{lang} is empty for {key!r}"
            numbers = set(PLACEHOLDER.findall(key))
            assert set(PLACEHOLDER.findall(value)) == numbers, f"{lang} placeholders for {key!r}"
            if key.startswith(" "):
                assert value.startswith((" ", "\u3000")), f"{lang} dropped the leading space on {key!r}"
            if key.endswith(" ") and not key.endswith("\n"):
                assert value.endswith((" ", "\u3000")), f"{lang} dropped the trailing space on {key!r}"
            if key.startswith("\n"):
                assert value.startswith("\n"), f"{lang} dropped the leading newline on {key!r}"
            for token in KEEP_TOKENS:
                if token in key:
                    assert token in value, f"{lang} changed {token} in {key!r}"


def test_system_language_names_and_regional_wording():
    rows = load_rows()
    system = rows["System"]
    for lang, expected in SYSTEM.items():
        assert system[lang] == expected
    shared = rows["This is a shared computer"]
    assert "computadora" in shared["es_MX"]
    assert "ordenador" in shared["es_ES"]
    assert "电脑" in shared["zh_CN"] or "计算机" in shared["zh_CN"]
    assert "電腦" in shared["zh_TW"]
    assert "电脑" not in shared["zh_TW"]
    assert "计算机" not in shared["zh_TW"]
    accounts = rows["You can keep up to {0} accounts. Remove one to add another."]
    assert "você" in accounts["pt_BR"].lower()
    assert "você" not in accounts["key"]


def test_formatted_and_visible_strings_are_keys():
    rows = load_rows()
    missing = sorted((_locale_strings() | _assigned_ui_strings()) - set(rows))
    assert missing == [], missing[:12]


def test_fonts_are_packed_unchanged():
    for relative in FONTS:
        path = ROOT / relative
        assert path.is_file() and path.stat().st_size > 1000, relative
        importer = (ROOT / f"{relative}.import").read_text(encoding="utf-8")
        assert 'importer="keep"' in importer
    catalog_import = (ROOT / "localizations" / "messages.csv.import").read_text(encoding="utf-8")
    assert 'importer="keep"' in catalog_import
    guide = (ROOT / "localizations" / "HOW_TO_TRANSLATE.txt").read_text(encoding="utf-8")
    assert "{0}" in guide and "zh_TW" in guide and "en cell" in guide
