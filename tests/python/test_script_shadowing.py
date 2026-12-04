"""A launcher script that does not parse takes the whole app down.

Blazium 4.3.2 refuses a `var` or a `for` variable that reuses the name of a parameter
of the function or lambda around it. The editor then cannot load the scene that uses
the script, the export leaves every scene out, and the installed launcher exits with
"Cannot open file res://scenes/boot.tscn". The GDScript tests in CI run stock Godot,
which accepts it, so this check keeps the mistake out of scripts/.
"""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FUNC = re.compile(r"\bfunc\b\s*\w*\s*\(([^)]*)\)")
DECL = re.compile(r"^\s*(?:var|const)\s+(\w+)|^\s*for\s+(\w+)\s+in\b")


def _params(raw: str) -> list[str]:
    names = []
    for part in raw.split(","):
        name = re.split(r"[:=]", part.strip(), maxsplit=1)[0].strip()
        if name:
            names.append(name)
    return names


def shadowed_names(text: str) -> list[tuple[int, str]]:
    """Return (line number, name) for each declaration that reuses an enclosing parameter."""
    found: list[tuple[int, str]] = []
    stack: list[tuple[int, list[str]]] = []
    for number, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(line) - len(line.lstrip("\t "))
        while stack and indent <= stack[-1][0]:
            stack.pop()
        declared = DECL.match(line)
        if declared:
            name = declared.group(1) or declared.group(2)
            if any(name in params for _indent, params in stack):
                found.append((number, name))
        opened = FUNC.search(line)
        if opened and stripped.endswith(":"):
            stack.append((indent, _params(opened.group(1))))
    return found


def test_checker_flags_a_variable_that_reuses_a_parameter_in_a_lambda():
    source = (
        "func quote(uid: String, detail: String) -> void:\n"
        "\t_action(\"Pay\", func () -> void:\n"
        "\t\tvar detail := \"x\"\n"
        "\t)\n"
    )
    assert shadowed_names(source) == [(3, "detail")]


def test_checker_flags_a_for_variable_that_reuses_a_parameter():
    source = "func f(item: int) -> void:\n\tfor item in [1, 2]:\n\t\tpass\n"
    assert shadowed_names(source) == [(2, "item")]


def test_checker_accepts_names_that_differ_and_names_outside_the_function():
    source = (
        "func a(detail: String) -> void:\n"
        "\tpass\n"
        "\n"
        "func b() -> void:\n"
        "\tvar detail := 1\n"
        "\t_x(func (other: int) -> void:\n"
        "\t\tvar card_detail := other\n"
        "\t)\n"
    )
    assert shadowed_names(source) == []


def test_no_launcher_script_shadows_a_parameter():
    problems = []
    for path in sorted((ROOT / "scripts").glob("*.gd")) + sorted((ROOT / "tests").glob("*.gd")):
        for number, name in shadowed_names(path.read_text(encoding="utf-8")):
            problems.append(f"{path.relative_to(ROOT)}:{number} reuses the parameter name '{name}'")
    assert not problems, "\n".join(problems)
