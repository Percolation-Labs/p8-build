"""Stories declare what they prove, and the trace of their run checks it.

A test file says on its first line the modules whose clauses it asserts, as `# covers: tool-claim, tool-record`.
The agent who writes the story writes that line, as it would draw an arrow, and the surface owes the story to a
change of any module it names. Every story reaches the whole tool through its entry, so what it reaches says
nothing of what it proves, and reaching more than it declares is allowed: the trunk build catches what the surface
misses. The tool does not trust the line either: every clean copy that runs a story traces what it really called
(tools/p8_calls.py), and a module it declares and never called into is named, because the story cannot prove it.
"""
from __future__ import annotations

from p8lib.gitio import Json
from p8lib.jurisdiction import owners

COVERS = "# covers:"

def covers(text: str) -> set[str]:
    """The modules a test file declares on its first line. None declared is an empty set."""
    first = text.split("\n", 1)[0]
    return {m.strip() for m in first[len(COVERS):].split(",") if m.strip()} if first.startswith(COVERS) else set()

def own_module(test: str, mods: list[Json]) -> str | None:
    """The module whose home holds a test file, which it never needs to declare."""
    found = owners(test, [{"id": m["id"], "homes": m.get("homes", [])} for m in mods])
    return found[0] if found else None

def programs(s: Json) -> dict[str, str]:
    """Each program the schematic names as a command of one word, with the module that owns it."""
    return {t["id"].split()[1]: t["owner"] for t in s.get("things", []) if t["id"].startswith("command ") and len(t["id"].split()) == 2}

def called(trace: Json, s: Json) -> list[str]:
    """The modules one test file's trace reached: the owner of each file it called into or handed to a program, and
    of each program it started that the schematic names as a command."""
    mods, named = s.get("modules", []), programs(s)
    found = {o for f in trace.get("files", []) for o in owners(f, mods)[:1]}
    return sorted(found | {named[p] for p in trace.get("programs", []) if p in named})

def problems(traces: dict[str, Json], texts: dict[str, str], s: Json) -> list[str]:
    """One line for each story whose run never called into a module its first line declares: what it cannot prove."""
    out = []
    for test, trace in sorted(traces.items()):
        missing = sorted(covers(texts.get(test, "")) - set(called(trace, s)) - {own_module(test, s.get("modules", []))})
        if missing:
            out.append("%s: declares %s on its first line, and its traced run never called into it, so a change there would owe a story that "
                       "cannot prove it. Name only the modules whose clauses it asserts." % (test, ", ".join(missing)))
    return out
