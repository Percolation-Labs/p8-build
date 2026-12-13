"""The caps that are read off one file at a time: its lines, and the types, the length and the branches of its functions.

A file is judged in whichever folder it lies in, so a copy in a scratch space is answered before it is shared.
"""
from __future__ import annotations

import ast, os
from typing import Union

from p8lib.gitio import Json, PKG, ROOT
from p8lib.settings import PARAMS, setting
from p8lib.check.arrows import parsed
from p8lib.check.ocaml import functions

FunctionNode = Union[ast.FunctionDef, ast.AsyncFunctionDef]

BRANCHES = (ast.If, ast.For, ast.While, ast.Try, ast.With, ast.BoolOp, ast.IfExp, ast.ExceptHandler, ast.comprehension)

def untyped(where: str, f: FunctionNode) -> list[str]:
    """The parameters and the return of one function that have no type."""
    args = f.args.posonlyargs + f.args.args + f.args.kwonlyargs + [x for x in (f.args.vararg, f.args.kwarg) if x]
    missing = [x.arg for x in args if x.annotation is None and x.arg not in ("self", "cls")]
    bad = ["%s: no type on %s" % (where, ", ".join(missing))] if missing else []
    return bad + (["%s: no return type" % where] if f.returns is None else [])

def size_problems(where: str, lines: int, branches: int, q: dict[str, Json]) -> list[str]:
    """What one function of any language breaks of the caps on its length and its branches."""
    bad = []
    if q.get("max_function_lines") and lines > q["max_function_lines"]:
        bad.append("%s: %d lines, the limit is %d" % (where, lines, q["max_function_lines"]))
    if q.get("max_branches") and branches > q["max_branches"]:
        bad.append("%s: %d branches, the limit is %d" % (where, branches, q["max_branches"]))
    return bad

def function_problems(where: str, f: FunctionNode, q: dict[str, Json]) -> list[str]:
    """What one Python function breaks of the quality settings: its types, its length and its branches."""
    bad = untyped(where, f) if q.get("typed") else []
    lines = (f.end_lineno or f.lineno) - f.lineno + 1
    return bad + size_problems(where, lines, sum(isinstance(n, BRANCHES) for n in ast.walk(f)), q)

KIND_ENDINGS: dict[str, tuple[str, ...]] = {"json": (".json",), "lock": (".lock", "-lock.json", "-lock.yaml")}

def lines_of_text(rel: str, root: str) -> int | None:
    """How many lines a file has, or None when it is not text."""
    with open(os.path.join(root, rel), "rb") as f:
        data = f.read()
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        return None
    return None if b"\0" in data else data.count(b"\n") + (1 if data and not data.endswith(b"\n") else 0)

def file_problems(files: list[str], root: str = ROOT) -> list[str]:
    """Tracked text files longer than quality.max_file_lines, whatever they hold. The only files left out are
    the kinds named in quality.uncapped_kinds."""
    cap = setting("quality.max_file_lines")
    spared = tuple(e for kind in setting("quality.uncapped_kinds") for e in KIND_ENDINGS[kind])
    bad = []
    for rel in files:
        lines = None if rel.endswith(spared) else lines_of_text(rel, root)
        if lines is not None and lines > cap:
            bad.append("%s: %d lines, the cap is %d. Split it." % (rel, lines, cap))
    return bad

def quality() -> dict[str, Json]:
    """The quality settings, by their name inside quality."""
    return {k.split(".")[1]: setting(k) for k in PARAMS if k.startswith("quality.")}

def ocaml_problems(sources: list[str], root: str = ROOT) -> list[str]:
    """The caps on length and branches, checked on every top-level function of these .ml files, measured from the
    text as p8lib.check.ocaml says. Types are the compiler's to judge in OCaml, so quality.typed is not asked here."""
    q = quality()
    bad: list[str] = []
    for rel in sources:
        with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as f:
            found = functions(f.read())
        for fn in found:
            bad += size_problems("%s:%d %s" % (rel, fn.line, fn.name), fn.lines, fn.branches, q)
    return bad

def quality_problems(sources: list[str], root: str = ROOT) -> list[str]:
    """Typing and size rules from the quality settings, checked on every function of these files. No model involved."""
    q = quality()
    bad: list[str] = []
    for rel in sources:
        try:
            tree = parsed(rel, root)
        except SyntaxError:  # the arrow check reports a file that does not parse
            continue
        for f in ast.walk(tree):
            if isinstance(f, (ast.FunctionDef, ast.AsyncFunctionDef)):
                bad += function_problems("%s:%d %s" % (rel, f.lineno, f.name), f, q)
    return bad

def ocaml_sources(files: list[str]) -> list[str]:
    """The OCaml implementation files among these, less test files named test_*.ml or *_test.ml. An interface, .mli,
    holds no function body. Tests are left out as Python's are: the function caps judge the code a project builds,
    and Python's are measured on the package alone, never on its tests."""
    def test(name: str) -> bool:
        return name.startswith("test_") or name.endswith("_test.ml")
    return [f for f in files if f.endswith(".ml") and not test(os.path.basename(f))]

def over_the_caps(files: list[str], root: str) -> list[str]:
    """What the caps say about these files alone, read in the folder they are edited in. It is what p8 check says of
    them once they are shared, asked before, and it starts no process."""
    sources = [f for f in files if f.startswith(PKG + "/") and f.endswith(".py")]
    return file_problems(files, root) + quality_problems(sources, root) + ocaml_problems(ocaml_sources(files), root)
