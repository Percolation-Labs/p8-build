"""Clauses: read from the commit messages of the trunk, oldest first."""
from __future__ import annotations

import sys

from p8lib.gitio import Args, git, schematic

Clause = dict[str, str]         # id, text and the commit that introduced it

def clauses() -> tuple[dict[str, Clause], dict[str, Clause]]:
    """The clauses in the commit messages of the trunk: the live ones and the superseded ones, by id."""
    log = git("log", "--reverse", "--format=%H%n%B%n==END==").stdout
    live: dict[str, Clause] = {}
    dead: dict[str, Clause] = {}
    for block in log.split("==END==\n"):
        lines = block.strip().split("\n")
        if not lines or not lines[0]:
            continue
        sha = lines[0][:8]
        for l in lines[1:]:
            if l.startswith("Clause: "):
                cid, _, text = l[8:].partition(": ")
                live[cid] = {"id": cid, "text": text, "commit": sha}
            elif l.startswith("Supersedes: "):
                old = l[12:].strip()
                if old in live:
                    dead[old] = live.pop(old)
    return live, dead

def prefix_of(cid: str) -> str:
    """The part of a clause id before its number: STK of STK-2."""
    return cid.rpartition("-")[0]

def prefix_named(name: str, ids: list[str]) -> str:
    """The prefix a name stands for: itself when a clause has it, or the one the schematic gives the module of that
    name. Any other name is refused with the names there are."""
    prefixes = {prefix_of(i) for i in ids}
    modules = {m["id"]: m["prefix"] for m in schematic()["modules"] if m.get("prefix")}
    if name in prefixes or name in modules.values():
        return name
    if name not in modules:
        sys.exit("p8: no module and no clause prefix is named %s.\nPrefixes: %s\nModules: %s" % (
            name, ", ".join(sorted(prefixes | set(modules.values()))), ", ".join(sorted(modules))))
    return modules[name]

def cmd_clauses(a: Args) -> None:
    """Every live clause with its text, and how many were superseded. With a module or a prefix, only the clauses of
    that prefix and the count for it. Modules that share a prefix share their clauses."""
    live, dead = clauses()
    within = ""
    if a.name is not None:
        prefix = prefix_named(a.name, [*live, *dead])
        live, dead = ({i: c for i, c in found.items() if prefix_of(i) == prefix} for found in (live, dead))
        within = " in %s" % prefix
    for c in sorted(live.values(), key=lambda c: c["id"]):
        print("%-7s %s" % (c["id"], c["text"]))
    print("%d live, %d superseded%s" % (len(live), len(dead), within))
