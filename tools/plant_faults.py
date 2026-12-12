"""Plant one small fault at a time in the built code and record which tests catch it. No model involved.

Runs on a temporary copy, so the working directory is never touched. Python is run with -B so that no
stale bytecode from one planted fault can be reused for the next. Usage, from inside a project: python3 <p8-build>/tools/plant_faults.py [--json]"""
import argparse, ast, json, os, re, shutil, subprocess, sys, tempfile
from typing import TypedDict


class Fault(TypedDict):
    """One planted fault and the tests that failed because of it. No test in killed_by means it went uncaught."""
    file: str
    kind: str
    line: int
    killed_by: list[str]


CMP: dict[type[ast.cmpop], type[ast.cmpop]] = {
    ast.Lt: ast.LtE, ast.LtE: ast.Lt, ast.Gt: ast.GtE, ast.GtE: ast.Gt, ast.Eq: ast.NotEq, ast.NotEq: ast.Eq,
    ast.Is: ast.IsNot, ast.IsNot: ast.Is, ast.In: ast.NotIn, ast.NotIn: ast.In}


def project_root() -> str:
    """The nearest folder above the current one that holds .p8/schematic.json."""
    src = os.getcwd()
    while not os.path.exists(os.path.join(src, ".p8", "schematic.json")):
        if os.path.dirname(src) == src:
            sys.exit("plant_faults: run from inside a project")
        src = os.path.dirname(src)
    return src


def built_files(src: str) -> tuple[str, list[str]]:
    """The package and the file of each built module that is there: a module one of whose homes is its
    implementation folder. A card on a design module, or a module not built yet, has nothing to plant in."""
    with open(os.path.join(src, ".p8", "schematic.json")) as f:
        schematic = json.load(f)
    pkg = schematic["package"]
    files = ["%s/%s/_impl/__init__.py" % (pkg, m["id"]) for m in schematic["modules"] if "%s/%s/_impl" % (pkg, m["id"]) in m.get("homes", [])]
    return pkg, [f for f in files if os.path.exists(os.path.join(src, f))]


def copy_of(src: str, pkg: str) -> str:
    root = tempfile.mkdtemp(prefix="p8-faults-")
    for d in (pkg, "fakes", "tests"):
        shutil.copytree(os.path.join(src, d), os.path.join(root, d), ignore=shutil.ignore_patterns("__pycache__", ".pytest_cache"))
    return root


def docstrings(tree: ast.AST) -> set[int]:
    """The identity of every constant that is a docstring. Changing one changes no behaviour, so none is a site."""
    doc: set[int] = set()
    for n in ast.walk(tree):
        if isinstance(n, (ast.FunctionDef, ast.ClassDef, ast.Module)) and n.body and isinstance(n.body[0], ast.Expr) and isinstance(n.body[0].value, ast.Constant):
            doc.add(id(n.body[0].value))
    return doc


def operator_kind(n: ast.AST) -> str | None:
    if isinstance(n, ast.Compare):
        return "cmp" if type(n.ops[0]) in CMP else None
    if isinstance(n, ast.BinOp):
        return "arith" if isinstance(n.op, (ast.Add, ast.Sub)) else None
    if isinstance(n, ast.BoolOp):
        return "bool"
    if isinstance(n, ast.UnaryOp):
        return "not" if isinstance(n.op, ast.Not) else None
    return None


def statement_kind(n: ast.AST) -> str | None:
    if isinstance(n, ast.If):
        return "if"
    if isinstance(n, ast.Return):
        returns_none = n.value is None or (isinstance(n.value, ast.Constant) and n.value.value is None)
        return None if returns_none else "return"
    if isinstance(n, ast.Raise):
        return "raise"
    if isinstance(n, ast.Expr):
        return "call" if isinstance(n.value, ast.Call) else None
    return None


def constant_kind(n: ast.AST, doc: set[int]) -> str | None:
    if not isinstance(n, ast.Constant) or id(n) in doc:
        return None
    return "const" if isinstance(n.value, int) or (isinstance(n.value, str) and n.value) else None


def sites(tree: ast.AST) -> list[tuple[ast.AST, str]]:
    """Every place a fault can be planted, with the kind of fault that fits it."""
    doc = docstrings(tree)
    out: list[tuple[ast.AST, str]] = []
    for n in ast.walk(tree):
        kind = operator_kind(n) or statement_kind(n) or constant_kind(n, doc)
        if kind:
            out.append((n, kind))
    return out


def swap_operator(n: ast.AST) -> None:
    if isinstance(n, ast.Compare):
        n.ops[0] = CMP[type(n.ops[0])]()
    elif isinstance(n, ast.BinOp):
        n.op = ast.Sub() if isinstance(n.op, ast.Add) else ast.Add()
    elif isinstance(n, ast.BoolOp):
        n.op = ast.Or() if isinstance(n.op, ast.And) else ast.And()
    elif isinstance(n, ast.UnaryOp):
        n.op = ast.UAdd()
        n.operand = ast.Call(ast.Name("bool", ast.Load()), [n.operand], [])


def spoiled(value: object) -> bool | int | str:
    if isinstance(value, bool):
        return not value
    return value + 1 if isinstance(value, int) else ""


def apply(n: ast.AST, kind: str) -> None:
    """Plant the fault: change the node in place."""
    if kind in ("cmp", "arith", "bool", "not"):
        swap_operator(n)
    elif isinstance(n, ast.If):
        n.test = ast.UnaryOp(ast.Not(), n.test)
    elif isinstance(n, ast.Return):
        n.value = ast.Constant(None)
    elif isinstance(n, ast.Constant):
        n.value = spoiled(n.value)
    elif kind in ("raise", "call"):  # the statement becomes pass
        n.__class__ = ast.Pass
        n.__dict__.clear()
        n.__dict__.update(lineno=0, col_offset=0)


def run(root: str) -> list[str] | None:
    """The tests that fail in the copy, or None if the run did not end in time."""
    try:
        r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "--tb=no", "-p", "no:cacheprovider", "-rfE", "tests"],
                           cwd=root, capture_output=True, text=True, timeout=20)
    except subprocess.TimeoutExpired:
        return None
    return sorted(set(re.findall(r"^(?:FAILED|ERROR) (\S+)", r.stdout, re.M)))


def plant_in(root: str, f: str) -> list[Fault]:
    """Plant each fault that fits this file, one at a time, and put the file back as it was."""
    path = os.path.join(root, f)
    with open(path) as fh:
        src = fh.read()
    results: list[Fault] = []
    for i in range(len(sites(ast.parse(src)))):
        tree = ast.parse(src)
        node, kind = sites(tree)[i]
        line = getattr(node, "lineno", 0)
        apply(node, kind)
        try:
            new = ast.unparse(ast.fix_missing_locations(tree))
        except Exception:  # a fault that cannot be written back as source is not a fault a person could make
            continue
        with open(path, "w") as fh:
            fh.write(new)
        failed = run(root)
        results.append({"file": f.split("/")[1], "kind": kind, "line": line, "killed_by": failed if failed is not None else ["TIMEOUT"]})
    with open(path, "w") as fh:
        fh.write(src)
    return results


def keep(results: list[Fault]) -> str:
    """Write the results under the git dir, where the builder reads them. Returns the path."""
    gitdir = subprocess.run(["git", "rev-parse", "--absolute-git-dir"], capture_output=True, text=True).stdout.strip()
    os.makedirs(os.path.join(gitdir, "p8"), exist_ok=True)
    out = os.path.join(gitdir, "p8", "faults.json")
    with open(out, "w") as f:
        json.dump(results, f)
    return out


def main(argv: list[str]) -> None:
    ap = argparse.ArgumentParser(prog="plant_faults", description="Plant one small fault at a time and record which tests catch it.")
    ap.add_argument("--json", action="store_true", help="print the result as one JSON object and nothing else")
    as_json = ap.parse_args(argv).json
    pkg, files = built_files(project_root())
    root = copy_of(project_root(), pkg)
    try:
        base = run(root)
        if base != []:
            sys.exit("plant_faults: the tests must pass before a fault is planted. Failing: %s" % base)
        results = [r for f in files for r in plant_in(root, f)]
    finally:
        shutil.rmtree(root)
    out = keep(results)
    caught = sum(bool(r["killed_by"]) for r in results)
    if as_json:
        print(json.dumps({"planted": len(results), "caught": caught, "faults": results, "kept_in": out}))
        return
    for r in results:
        if not r["killed_by"]:
            print("uncaught  %-9s line %-4d %s" % (r["file"], r["line"], r["kind"]))
    print("%d faults planted, %d caught. Details in %s" % (len(results), caught, out))


if __name__ == "__main__":
    main(sys.argv[1:])
