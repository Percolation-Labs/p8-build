"""Stories declare what they prove, and the trace of their last run checks it.

A test file says on its first line the modules whose clauses it asserts, as `# covers: tool-claim, tool-record`.
The agent who writes the story writes that line, as it would draw an arrow, and the surface owes the story to a
change of any module it names. Every story reaches the whole tool through its entry, so what it reaches says
nothing of what it proves, and reaching more than it declares is allowed: the trunk build catches what the surface
misses. The tool does not trust the line either: every clean copy that runs a story traces what it really called
(tools/p8_calls.py), and a module it declares and never called into is named, because the story cannot prove it.
The trace of each story's newest run is kept on this machine with what the story's body was, so p8 check judges
the line as it stands against the run that body had.
"""
from __future__ import annotations

import hashlib, json, os

from p8lib.gitio import Json, P8DIR
from p8lib.jurisdiction import owners

COVERS = "# covers:"
def shared_p8dir() -> str:
    """The tool's folder in the repository's own Git folder, also from a worktree such as the view p8 try runs in,
    whose Git folder names the shared one in its commondir file. Read from the file, so no Git is started."""
    git_dir = os.path.dirname(P8DIR)
    try:
        with open(os.path.join(git_dir, "commondir")) as f:
            return os.path.join(os.path.normpath(os.path.join(git_dir, f.read().strip())), "p8")
    except OSError:
        return P8DIR

TRACES = os.path.join(shared_p8dir(), "story-calls.json")  # each story's newest trace on this machine, for every worktree of it

def covers(text: str) -> set[str]:
    """The modules a test file declares on its first line. None declared is an empty set."""
    first = text.split("\n", 1)[0]
    return {m.strip() for m in first[len(COVERS):].split(",") if m.strip()} if first.startswith(COVERS) else set()

def body_of(text: str) -> str:
    """The name of what a story does, its declaration left out: a line put right still meets the trace of its run."""
    below = text.split("\n", 1)[1] if "\n" in text else ""
    return hashlib.sha1((below if text.startswith(COVERS) else text).encode()).hexdigest()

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

def traced(raw: Json, texts: dict[str, str], s: Json) -> dict[str, Json]:
    """The trace of a run, by test file: the modules it called and the body it had then."""
    return {t: {"calls": called(r, s), "body": body_of(texts[t])} for t, r in raw.items() if t in texts}

def unreached(test: str, text: str, calls: list[str], s: Json) -> list[str]:
    """The modules a story's first line says it proves and its run never called into: what it cannot prove."""
    return sorted(covers(text) - set(calls) - {own_module(test, s.get("modules", []))})

def problems(traces: dict[str, Json], texts: dict[str, str], s: Json) -> list[str]:
    """One line for each story whose trace, taken on the body it has now, never called into a module it declares."""
    out = []
    for test, t in sorted(traces.items()):
        missing = unreached(test, texts[test], t["calls"], s) if test in texts and t["body"] == body_of(texts[test]) else []
        if missing:
            out.append("%s: declares %s on its first line, and its run traced at %s never called into it, so a change there would owe a story that "
                       "cannot prove it. Name only the modules whose clauses it asserts." % (test, ", ".join(missing), t.get("at", "here")))
    return out

def traced_here() -> dict[str, Json]:
    """Every story's newest trace on this machine."""
    try:
        with open(TRACES) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}

def keep(traces: dict[str, Json], commit: str) -> None:
    """Keep the traces of a run as each story's newest, with the commit they were taken on."""
    known = traced_here()
    known.update({t: dict(r, at=commit[:8]) for t, r in traces.items()})
    with open(TRACES + ".new", "w") as f:
        json.dump(known, f)
    os.replace(TRACES + ".new", TRACES)

def story_problems(root: str, files: list[str], s: Json) -> list[str]:
    """What p8 check says of the stories in these files, against their newest traces here."""
    traces = {t: r for t, r in traced_here().items() if t in files}
    texts = {}
    for t in traces:
        with open(os.path.join(root, t)) as f:
            texts[t] = f.read()
    return problems(traces, texts, s)
