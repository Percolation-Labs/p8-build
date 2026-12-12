"""The check: jurisdiction, arrows, the cap on gating tests and code quality, judged with no model."""
from __future__ import annotations

import ast, os, sys
from typing import Union

from p8lib.gitio import Args, Json, PKG, ROOT, schematic
from p8lib.record import event
from p8lib.settings import PARAMS, setting
from p8lib.jurisdiction import declares_jurisdiction, owners, tracked

FunctionNode = Union[ast.FunctionDef, ast.AsyncFunctionDef]

def module_of(path: str) -> str | None:
    """The module of the package a source file belongs to by its folder, for the arrow rule."""
    parts = path.split("/")
    return parts[1] if len(parts) > 2 and parts[0] == PKG else None

def package_sources() -> list[str]:
    """Every Python file of the package, as a path from the project root."""
    return [os.path.relpath(os.path.join(dirpath, fn), ROOT)
            for dirpath, _, files in os.walk(os.path.join(ROOT, PKG)) for fn in sorted(files) if fn.endswith(".py")]

def parsed(rel: str) -> ast.Module:
    """The syntax tree of one source file of the project."""
    with open(os.path.join(ROOT, rel)) as f:
        return ast.parse(f.read())

def imported_names(tree: ast.Module) -> list[str]:
    """Every module name a file imports."""
    names: list[str] = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            names += [n.name for n in node.names]
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            names.append(node.module)
    return names

def import_problems(rel: str, me: str, name: str, arrows: set[tuple[str, str]], aspects: set[str]) -> list[str]:
    """What is wrong with one import in one file of module me: a fake, a missing arrow or a reach behind an interface."""
    bad = ["%s: imports a fake (%s)" % (rel, name)] if name.split(".")[0] == "fakes" else []
    if not name.startswith(PKG + "."):
        return bad
    target = name.split(".")[1]
    if target == me:
        return bad
    if target not in aspects and (me, target) not in arrows:
        bad.append("%s: imports %s but the schematic has no arrow %s -> %s" % (rel, name, me, target))
    elif name != "%s.%s.interface" % (PKG, target):
        bad.append("%s: reaches behind the interface of %s (%s)" % (rel, target, name))
    return bad

def arrow_problems(s: Json) -> list[str]:
    """Imports that the schematic does not allow, in every file that belongs to a module."""
    arrows = {(x, y) for x, y in s["arrows"]}
    aspects = {m["id"] for m in s["modules"] if m["layer"] == "aspect"}
    bad: list[str] = []
    for rel in package_sources():
        me = module_of(rel)
        if me is None:
            continue
        try:
            tree = parsed(rel)
        except SyntaxError as e:
            bad.append("%s: does not parse (%s)" % (rel, e.msg))
            continue
        for name in imported_names(tree):
            bad += import_problems(rel, me, name, arrows, aspects)
    return bad

def cap_problems(s: Json) -> list[str]:
    """Surfaces with more gating tests than testing.cap_per_surface allows."""
    cap = setting("testing.cap_per_surface")
    bad = []
    for m in s["modules"]:
        p = os.path.join(ROOT, "tests", m["id"], "test_contract.py")
        if os.path.exists(p):
            n = sum(isinstance(x, ast.FunctionDef) and x.name.startswith("test_") for x in ast.parse(open(p).read()).body)
            if n > cap:
                bad.append("tests/%s: %d gating tests, the cap is %d. Remove or merge one." % (m["id"], n, cap))
    return bad

def written_by_hand(s: Json) -> list[str]:
    """Every pattern or hand-written box in the schematic. Jurisdiction is full paths, folders and module ids only."""
    bad = [".p8/schematic.json: module %s owns by a pattern (%s)" % (m["id"], w)
           for m in s["modules"] for w in m.get("files", []) + m.get("homes", []) if any(ch in w for ch in "*?[")]
    return bad + [".p8/schematic.json: card %s has a box written by hand" % c["id"] for c in s["cards"] if "box" in c]

def jurisdiction_problems(s: Json) -> list[str]:
    """Tracked files that belong to no module or to more than one, and anything in the schematic written as a pattern."""
    if not declares_jurisdiction(s):
        print("finding: this schematic still uses pattern boxes, so no file is checked against a module")
        return []
    bad = []
    for f in tracked():
        found = owners(f, s["modules"])
        if not found:
            bad.append("%s: in no module" % f)
        elif len(found) > 1:
            bad.append("%s: in more than one module (%s)" % (f, " and ".join(found)))
    return bad + written_by_hand(s)

def cmd_check(a: Args) -> None:
    """Judge the project against its schematic and settings: jurisdiction, arrows, the cap on gating tests and code quality."""
    s = schematic()
    bad = jurisdiction_problems(s) + arrow_problems(s) + cap_problems(s) + file_problems() + quality_problems()
    if not os.environ.get("P8_NO_RECORD"):  # a build or a bisect step checks many times and must not fill the board
        event("check", violations=len(bad))
    print("\n".join(bad) if bad else "schematic and imports agree")
    sys.exit(1 if bad else 0)

BRANCHES = (ast.If, ast.For, ast.While, ast.Try, ast.With, ast.BoolOp, ast.IfExp, ast.ExceptHandler, ast.comprehension)

def untyped(where: str, f: FunctionNode) -> list[str]:
    """The parameters and the return of one function that have no type."""
    args = f.args.posonlyargs + f.args.args + f.args.kwonlyargs + [x for x in (f.args.vararg, f.args.kwarg) if x]
    missing = [x.arg for x in args if x.annotation is None and x.arg not in ("self", "cls")]
    bad = ["%s: no type on %s" % (where, ", ".join(missing))] if missing else []
    return bad + (["%s: no return type" % where] if f.returns is None else [])

def function_problems(where: str, f: FunctionNode, q: dict[str, Json]) -> list[str]:
    """What one function breaks of the quality settings: its types, its length and its branches."""
    bad = untyped(where, f) if q.get("typed") else []
    lines = (f.end_lineno or f.lineno) - f.lineno + 1
    if q.get("max_function_lines") and lines > q["max_function_lines"]:
        bad.append("%s: %d lines, the limit is %d" % (where, lines, q["max_function_lines"]))
    branches = sum(isinstance(n, BRANCHES) for n in ast.walk(f))
    if q.get("max_branches") and branches > q["max_branches"]:
        bad.append("%s: %d branches, the limit is %d" % (where, branches, q["max_branches"]))
    return bad

def file_problems() -> list[str]:
    """Source files of the package that are longer than quality.max_file_lines."""
    cap = setting("quality.max_file_lines")
    bad = []
    for rel in package_sources():
        with open(os.path.join(ROOT, rel)) as f:
            lines = sum(1 for _ in f)
        if lines > cap:
            bad.append("%s: %d lines, the cap is %d. Split it." % (rel, lines, cap))
    return bad

def quality_problems() -> list[str]:
    """Typing and size rules from the quality settings, checked on every function in the package. No model involved."""
    q = {k.split(".")[1]: setting(k) for k in PARAMS if k.startswith("quality.")}
    bad: list[str] = []
    for rel in package_sources():
        try:
            tree = parsed(rel)
        except SyntaxError:  # the arrow check reports a file that does not parse
            continue
        for f in ast.walk(tree):
            if isinstance(f, (ast.FunctionDef, ast.AsyncFunctionDef)):
                bad += function_problems("%s:%d %s" % (rel, f.lineno, f.name), f, q)
    return bad
