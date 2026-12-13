"""Clauses: read from the commit messages of the trunk, oldest first, and which of them a test names."""
from __future__ import annotations

import ast, os, re, sys

from p8lib.gitio import Args, ROOT, git, schematic

Clause = dict[str, str]         # id, text, the commit that introduced it and the card that commit names, or ""

ID = re.compile(r"\b[A-Z][A-Z0-9]*-[0-9]+\b")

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
        card = next((l[6:].strip() for l in lines if l.startswith("Card: ")), "")
        for l in lines[1:]:
            if l.startswith("Clause: "):
                cid, _, text = l[8:].partition(": ")
                live[cid] = {"id": cid, "text": text, "commit": sha, "card": card}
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

def said_by(path: str) -> str:
    """What the tests of one file say they test: the docstrings of its functions, or for a language that has none, the
    whole file."""
    with open(os.path.join(ROOT, path), encoding="utf-8", errors="ignore") as f:
        text = f.read()
    if not path.endswith(".py"):
        return text
    try:
        tree = ast.parse(text)
    except SyntaxError:  # p8 check reports a file that does not parse
        return ""
    return "\n".join(ast.get_docstring(n) or "" for n in ast.walk(tree) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)))

def untested(live: dict[str, Clause]) -> list[str]:
    """The live clauses no test names, by id. A clause is a promise that any later commit can break, so one with no
    test is shown as one. A test is looked for in every file under a folder named test or tests, as it stands here,
    but for the scratch tests, which gate nothing."""
    files = git("ls-files", "--cached", "--others", "--exclude-standard").stdout.splitlines()
    tests = [f for f in files if {"test", "tests"} & set(f.split("/")[:-1]) and os.path.isfile(os.path.join(ROOT, f))
             and not os.path.basename(f).startswith("scratch_")]
    named = {i for f in tests for i in ID.findall(said_by(f))}
    return sorted(i for i in live if i not in named)

def cmd_clauses(a: Args) -> None:
    """Every live clause with its text, and how many were superseded. One that no test names is marked. With a module or a prefix, only the clauses of
    that prefix and the count for it. Modules that share a prefix share their clauses."""
    live, dead = clauses()
    within = ""
    if a.name is not None:
        prefix = prefix_named(a.name, [*live, *dead])
        live, dead = ({i: c for i, c in found.items() if prefix_of(i) == prefix} for found in (live, dead))
        within = " in %s" % prefix
    bare = untested(live)
    for c in sorted(live.values(), key=lambda c: c["id"]):
        print("%-7s %s%s" % (c["id"], c["text"], "  [no test names it]" if c["id"] in bare else ""))
    print("%d live, %d superseded%s%s" % (len(live), len(dead), within, ", %d named by no test" % len(bare) if bare else ""))
