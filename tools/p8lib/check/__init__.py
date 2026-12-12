"""The check: jurisdiction, arrows, the cap on tests of every module, the cap on lines of every text file, code
quality and whether the host will load the workflows, judged with no model."""
from __future__ import annotations

import ast, os, subprocess, sys
from typing import Union

from p8lib.gitio import Args, ENTRY, Json, PKG, ROOT, schematic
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

def own_files(found: list[str]) -> list[str]:
    """The files this project's check judges, from the files a commit holds or could take. A folder with a schematic
    of its own is another project, with its own modules and settings, and its files are judged by the check run there."""
    # own_files(tracked()) is the one list of files the check judges. cmd_check takes it once for every rule, and the
    # Python pack of the core calls this same expression, so p8 check and p8b check cannot disagree on what they saw.
    mark = "/.p8/schematic.json"
    inner = tuple(f[:-len(mark)] + "/" for f in found if f.endswith(mark))
    return [f for f in found if not f.startswith(inner) and os.path.isfile(os.path.join(ROOT, f))]

def is_test_file(rel: str) -> bool:
    """Whether the test runner of this language collects a file by its name. Scratch tests gate nothing."""
    name = os.path.basename(rel)
    return name.endswith(".py") and (name.startswith("test_") or name.endswith("_test.py"))

def gated_module(rel: str, mods: list[Json]) -> str | None:
    """The module a test file gates: the one whose home folder it sits in, or else the one that lists it. A design
    module may list a contract test by its path to keep it from the builder, and the test still gates the builder."""
    by_home = owners(rel, [{"id": m["id"], "homes": m.get("homes", [])} for m in mods])
    found = by_home or owners(rel, mods)
    return found[0] if found else None

def tests_in(rel: str) -> int:
    """How many tests one file holds: its top-level test functions and the test methods of its test classes."""
    try:
        body = parsed(rel).body
    except SyntaxError:
        return 0
    funcs = [x for x in body if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))]
    for c in body:
        if isinstance(c, ast.ClassDef) and c.name.startswith("Test"):
            funcs += [x for x in c.body if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))]
    return sum(f.name.startswith("test_") for f in funcs)

def cap_problems(s: Json, files: list[str]) -> list[str]:
    """Modules gated by more tests than testing.cap_per_surface allows, counted over every tracked test file."""
    cap = setting("testing.cap_per_surface")
    held: dict[str, dict[str, int]] = {}
    for rel in files:
        mod = gated_module(rel, s["modules"]) if is_test_file(rel) else None
        if mod is not None:
            held.setdefault(mod, {})[rel] = tests_in(rel)
    return ["%s: %d gating tests on module %s, the cap is %d. Remove or merge one." % (", ".join(sorted(by)), sum(by.values()), mod, cap)
            for mod, by in sorted(held.items()) if sum(by.values()) > cap]

def written_by_hand(s: Json) -> list[str]:
    """Every pattern or hand-written box in the schematic. Jurisdiction is full paths, folders and module ids only."""
    bad = [".p8/schematic.json: module %s owns by a pattern (%s)" % (m["id"], w)
           for m in s["modules"] for w in m.get("files", []) + m.get("homes", []) if any(ch in w for ch in "*?[")]
    return bad + [".p8/schematic.json: card %s has a box written by hand" % c["id"] for c in s["cards"] if "box" in c]

def jurisdiction_problems(s: Json, files: list[str]) -> list[str]:
    """Files that belong to no module or to more than one, and anything in the schematic written as a pattern. A new
    file no commit holds yet is judged like a tracked one: a stray file is a hole, since no card can commit it."""
    if not declares_jurisdiction(s):
        print("finding: this schematic still uses pattern boxes, so no file is checked against a module")
        return []
    bad = []
    for f in files:
        found = owners(f, s["modules"])
        if not found:
            bad.append("%s: in no module" % f)
        elif len(found) > 1:
            bad.append("%s: in more than one module (%s)" % (f, " and ".join(found)))
    return bad + written_by_hand(s)

WORKFLOWS = ".github/workflows/"   # the one folder a host loads a workflow from, and it loads each file whole or not at all

CHECKER = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(ENTRY))), "core", "ci", "check-workflows.sh")

def workflow_problems(files: list[str]) -> list[str]:
    """What the host will refuse to load, judged by the script that ships beside the tool. A host refuses a whole
    workflow file for one expression that reads a context it may not read there, and answers with a run that has no
    jobs, so nothing on the host says what was wrong: the cheapest place to learn of it is here, before the commit
    rather than after the merge. [PHIL-22] Every line the script prints is a problem, and a copy of the tool that
    does not carry the script judges no workflow and says so."""
    flows = [f for f in files if f.startswith(WORKFLOWS) and f.endswith((".yml", ".yaml"))]
    if not flows:
        return []
    if not os.path.isfile(CHECKER):
        print("finding: this copy of p8 does not carry %s, so none of the %d workflows was judged" % (CHECKER, len(flows)))
        return []
    r = subprocess.run(["sh", CHECKER, *flows], cwd=ROOT, capture_output=True, text=True)
    return [l for l in (r.stdout + r.stderr).splitlines() if l.strip()] if r.returncode else []

HOLE = ("p8: a file in no module is a hole in the schematic, whether a commit holds it or it is new in the folder, because no "
        "card can commit it. Move it into a module's folder, or ask for a module to own it: p8 need .p8/schematic.json "
        '--agent <you> --why "...". ' "If it is not the project's, delete it or name it in .gitignore.")

def cmd_check(a: Args) -> None:
    """Judge the project against its schematic and settings: jurisdiction, arrows, the cap on gating tests, code
    quality, and whether the host will load the project's workflows."""
    files = own_files(tracked())
    s = schematic()
    bad = (jurisdiction_problems(s, files) + arrow_problems(s) + cap_problems(s, files) + file_problems(files)
           + quality_problems() + workflow_problems(files))
    if not os.environ.get("P8_NO_RECORD"):  # a build or a bisect step checks many times and must not fill the board
        event("check", violations=len(bad))
    print("\n".join(bad) if bad else "schematic and imports agree")
    if any(b.endswith(": in no module") for b in bad):
        print(HOLE, file=sys.stderr)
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

KIND_ENDINGS: dict[str, tuple[str, ...]] = {"json": (".json",), "lock": (".lock", "-lock.json", "-lock.yaml")}

def lines_of_text(rel: str) -> int | None:
    """How many lines a file has, or None when it is not text."""
    with open(os.path.join(ROOT, rel), "rb") as f:
        data = f.read()
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        return None
    return None if b"\0" in data else data.count(b"\n") + (1 if data and not data.endswith(b"\n") else 0)

def file_problems(files: list[str]) -> list[str]:
    """Tracked text files longer than quality.max_file_lines, whatever they hold. The only files left out are
    the kinds named in quality.uncapped_kinds."""
    cap = setting("quality.max_file_lines")
    spared = tuple(e for kind in setting("quality.uncapped_kinds") for e in KIND_ENDINGS[kind])
    bad = []
    for rel in files:
        lines = None if rel.endswith(spared) else lines_of_text(rel)
        if lines is not None and lines > cap:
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
