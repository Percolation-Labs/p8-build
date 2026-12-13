"""The topology against the code: every crossing of a module's boundary that the code shows must be drawn.

A thing (a ref, a file, a setting, an environment variable, a command, a type) has exactly one owner module. Any other
module that touches it has an edge to it. A thing that two modules touch and the schematic does not draw is a hole,
as a file in no module is. Culture (the toolchain and its environment, style, format) is not drawn, and what only one
module names is its own business. Order and time cannot be seen in code, so they are not judged here.
"""
from __future__ import annotations

import ast

from p8lib.gitio import Json
from p8lib.jurisdiction import owners
from p8lib.settings import PARAMS
from p8lib.check.mentions import REF, Mention, mentions
from p8lib.check.verbs import writes

KINDS = ("type", "ref", "file", "setting", "env", "command")
DOES = ("read", "write", "run")

def declared(s: Json) -> tuple[dict[str, str], dict[tuple[str, str], set[str]]]:
    """Each drawn thing with its owner, and each (module, thing) an edge joins with what its edges say it does."""
    things = {t["id"]: t["owner"] for t in s.get("things", [])}
    edges: dict[tuple[str, str], set[str]] = {}
    for e in s.get("edges", []):
        if "does" in e:
            edges.setdefault((e["from"], e["to"]), set()).add(e["does"])
    return things, edges

def drawing_problems(s: Json) -> list[str]:
    """Things and edges that name what is not drawn, or say what an edge cannot."""
    ids = {m["id"] for m in s["modules"]}
    things = [t.get("id", "") for t in s.get("things", [])]
    bad = [".p8/schematic.json: thing %s is drawn twice" % t for t in sorted({t for t in things if things.count(t) > 1})]
    for t in s.get("things", []):
        if t.get("id", "").split(" ")[0] not in KINDS or t.get("owner") not in ids:
            bad.append(".p8/schematic.json: thing %s needs an id \"<kind> <name>\" with a kind of %s, and an owner that is a module" % (t.get("id"), ", ".join(KINDS)))
    for e in s.get("edges", []):
        bad += edge_problems(e, ids, set(things))
    return bad

def edge_problems(e: Json, ids: set[str], things: set[str]) -> list[str]:
    """What one edge gets wrong: a module it starts from or flows to, the thing it touches, what it does."""
    where = ".p8/schematic.json: edge %s -> %s" % (e.get("from"), e.get("to"))
    if e.get("from") not in ids:
        return ["%s starts from %s, which is not a module" % (where, e.get("from"))]
    if "carries" in e:
        ok = e.get("to") in ids and e["carries"] in things and e["carries"].startswith("type ")
        return [] if ok else ["%s carries %s: a flow goes to a module and carries a drawn type" % (where, e["carries"])]
    if e.get("to") not in things or e.get("does") not in DOES:
        return ["%s: an edge goes to a drawn thing and does one of %s" % (where, ", ".join(DOES))]
    return []

def touched(root: str, files: list[str], s: Json) -> dict[str, dict[str, list[str]]]:
    """For each thing the code names, the modules that name it and, for each, the first file that does."""
    commands = [t["id"][len("command "):] for t in s.get("things", []) if t["id"].startswith("command ")]
    sources = [f for f in files if f.endswith((".py", ".ml")) and not a_test(f)]
    refs = {m for f in sources for m in REF.findall(open_text(root, f))}
    out: dict[str, dict[str, list[str]]] = {}
    for f in sources:
        mod = owners(f, s["modules"])
        if len(mod) != 1:
            continue
        for kind, name in sorted(safe_mentions(root, f, commands, refs)):
            out.setdefault("%s %s" % (kind, name), {}).setdefault(mod[0], []).append(f)
    return out

def a_test(rel: str) -> bool:
    """Whether a file is a test. A test builds a world to run a module in, so what it names is the module's own."""
    parts = rel.split("/")
    return "test" in parts or "tests" in parts or parts[-1].startswith("test_")

def open_text(root: str, rel: str) -> str:
    """The text of a file."""
    with open("%s/%s" % (root, rel), encoding="utf-8") as f:
        return f.read()

def written(root: str, files: list[str], s: Json) -> set[tuple[str, str]]:
    """Each (module, file thing) the module's Python code writes."""
    out: set[tuple[str, str]] = set()
    for f in [f for f in files if f.endswith(".py") and not a_test(f)]:
        mod = owners(f, s["modules"])
        try:
            names = writes(ast.parse(open_text(root, f))) if len(mod) == 1 else set()
        except SyntaxError:
            names = set()  # the check of syntax says so on its own
        out |= {(mod[0], "file " + n) for n in names}
    return out

def verb_problems(root: str, files: list[str], s: Json) -> list[str]:
    """Every module whose code writes a thing another module owns while its edges to it only read or run it."""
    things, edges = declared(s)
    return [".p8/schematic.json: the module %s writes %s, which %s owns, and its edge says it does %s. Draw it as "
            "{\"from\": \"%s\", \"to\": \"%s\", \"does\": \"write\"}" % (mod, thing, things[thing], " and ".join(sorted(edges[(mod, thing)])), mod, thing)
            for mod, thing in sorted(written(root, files, s))
            if thing in things and things[thing] != mod and (mod, thing) in edges and "write" not in edges[(mod, thing)]]

def safe_mentions(root: str, rel: str, commands: list[str], refs: set[str]) -> set[Mention]:
    """What a file names, or nothing when it does not parse: the check of syntax says so on its own."""
    try:
        return mentions(root, rel, list(PARAMS), commands, refs)
    except SyntaxError:
        return set()

def crossing_problems(root: str, files: list[str], s: Json) -> list[str]:
    """Every crossing the code shows that the schematic does not draw: a thing two modules touch with no owner drawn,
    and a module that touches a thing another module owns with no edge to it."""
    things, edges = declared(s)
    bad = drawing_problems(s)
    for thing, by in sorted(touched(root, files, s).items()):
        owner = things.get(thing)
        if owner is None and len(by) > 1:
            bad.append("%s: %s is touched by the modules %s and is not drawn. Draw it in things with one owner, and an edge "
                       "from each other module that touches it" % (by[sorted(by)[0]][0], thing, ", ".join(sorted(by))))
        for mod in sorted(by) if owner else []:
            if mod != owner and (mod, thing) not in edges:
                bad.append("%s: the module %s touches %s, which %s owns, with no edge. Draw {\"from\": \"%s\", \"to\": \"%s\", "
                           "\"does\": \"read|write|run\"}" % (by[mod][0], mod, thing, owner, mod, thing))
    return bad + verb_problems(root, files, s)
