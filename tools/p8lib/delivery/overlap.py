"""Whether two changes made side by side can meet: the work of one side touches, uses or is used by the other's.

Two changes from one merge-base can break each other only where their surfaces meet: the same module, one arrow of
the schematic between their modules either way, or an import in a Python file one side changed that reaches a module
the other side changed. The last catches what the schematic does not draw, such as a test that imports another
module's insides (S14). Changes that do not meet were each verified on their own and stand together.
"""
from __future__ import annotations

import ast

from p8lib.gitio import Json, OBJECTS
from p8lib.delivery.surface import changed_between, files_at, owner_of, users_of

def import_names(text: str) -> list[str]:
    """The dotted names a Python file imports. None of them when it does not parse."""
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return []
    names = [n.name for s in ast.walk(tree) if isinstance(s, ast.Import) for n in s.names]
    return names + [s.module for s in ast.walk(tree) if isinstance(s, ast.ImportFrom) and s.module]

def imported(paths: list[str], files: dict[str, str], mods: list[Json]) -> set[str]:
    """The modules that the Python files among these paths import from, as the commit holding files has them."""
    out: set[str] = set()
    for path in (p for p in paths if p.endswith(".py") and p in files):
        found = OBJECTS.read(files[path])
        names = import_names(found[2].decode(errors="replace")) if found else []
        out |= set(owner_of([n.replace(".", "/") + ".py" for n in names], mods).values())
    return out

def meeting(ours: set[str], theirs: set[str], arrows: list[list[str]]) -> set[str]:
    """Their modules that ours are, use or are used by."""
    return theirs & (ours | users_of(arrows, ours)) | {m for m in theirs if users_of(arrows, {m}) & ours}

def met(base: str, mine: str, trunk: str, s: Json) -> list[str]:
    """Where what mine changed since base meets what the trunk changed since base, one line for each, or none."""
    mods, arrows = s.get("modules", []), s.get("arrows", [])
    ours, theirs = changed_between(base, mine), changed_between(base, trunk)
    a, b = set(owner_of(ours, mods).values()), set(owner_of(theirs, mods).values())
    out = ["both changed or one uses the other: %s" % ", ".join(sorted(meeting(a, b, arrows)))] if meeting(a, b, arrows) else []
    seen = (imported(ours, files_at(mine), mods) & b) | (imported(theirs, files_at(trunk), mods) & a)
    return out + (["a changed file imports from what the other side changed: %s" % ", ".join(sorted(seen))] if seen else [])
