#!/usr/bin/env python3
"""The Python language pack for the P8 Build core. See core/PROTOCOL.md.

Called as `pack.py <verb>` with one JSON request on standard input. Answers with one JSON object on
standard output.
  facts   -> read here, with ast. Facts only: the core judges them (Contract.judge)
  check   -> tools/p8.py check. Retired: kept until the check stage calls Contract.check
  test    -> pytest
  faults  -> tools/plant_faults.py
"""
import ast, json, os, re, subprocess, sys, time

PROTOCOL = 1
VERBS = ["describe", "facts", "check", "test", "faults"]
HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.environ.get("P8_TOOLS") or os.path.normpath(os.path.join(HERE, "..", "..", "..", "tools"))


def run(args: list[str], cwd: str) -> subprocess.CompletedProcess:
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, env=env)


def tool(name: str) -> str:
    path = os.path.join(TOOLS, name)
    if not os.path.exists(path):
        raise RuntimeError("cannot find %s. Set P8_TOOLS to the folder that holds it." % path)
    return path


def describe(req: dict) -> dict:
    return {"ok": True, "pack": "python", "protocol": PROTOCOL, "verbs": VERBS}


def check(req: dict) -> dict:
    r = run([sys.executable, tool("p8.py"), "check"], req["project"]["root"])
    lines = [l for l in r.stdout.splitlines() if l.strip()]
    if r.returncode == 0:
        return {"ok": True, "problems": []}
    if r.returncode != 1 or not lines:
        raise RuntimeError("p8.py check ended with code %d: %s" % (r.returncode, (r.stderr.strip() or r.stdout.strip())[-400:]))
    problems = []
    for l in lines:
        where, _, what = l.partition(": ")
        problems.append({"where": where, "what": what, "message": l})
    return {"ok": False, "problems": problems}


BRANCHES = (ast.If, ast.For, ast.While, ast.Try, ast.With, ast.BoolOp, ast.IfExp, ast.ExceptHandler, ast.comprehension)
FunctionNode = ast.FunctionDef | ast.AsyncFunctionDef


def source_files(root: str, package: str) -> list[str]:
    """Every .py file under the package, relative to the project root, sorted."""
    found = []
    for dirpath, _, names in os.walk(os.path.join(root, package)):
        found += [os.path.relpath(os.path.join(dirpath, n), root).replace(os.sep, "/") for n in names if n.endswith(".py")]
    return sorted(found)


def imported_names(tree: ast.Module) -> list[str]:
    """Absolute imports in the order of the source. A relative import names no module the schematic draws."""
    found: list[tuple[int, int, str]] = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            found += [(node.lineno, node.col_offset, n.name) for n in node.names]
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            found.append((node.lineno, node.col_offset, node.module))
    return [name for _, _, name in sorted(found, key=lambda f: f[:2])]


def function_fact(path: str, f: FunctionNode) -> dict[str, object]:
    a = f.args
    params = a.posonlyargs + a.args + a.kwonlyargs + [x for x in (a.vararg, a.kwarg) if x]
    return {"file": path, "line": f.lineno, "name": f.name,
            "untyped": [x.arg for x in params if x.annotation is None and x.arg not in ("self", "cls")],
            "return_typed": f.returns is not None,
            "lines": (f.end_lineno or f.lineno) - f.lineno + 1,
            "branches": sum(isinstance(n, BRANCHES) for n in ast.walk(f))}


def file_facts(root: str, path: str, s: dict) -> tuple[dict[str, object], list[dict[str, object]]]:
    """One file: what it is and imports, and its functions in the order of the source. The module of the file and
    the module each import lands in are asked of the tool, which reads them from the schematic's file ownership, so
    the two checks cannot resolve one import two ways. The tool is imported here and not at the top of the pack,
    because it reads its project from the working directory, which judged() sets."""
    from p8lib.check.arrows import import_fact, module_of
    fact: dict[str, object] = {"path": path, "module": module_of(path, s), "imports": [], "unparsed": None}
    try:
        with open(os.path.join(root, path)) as f:
            tree = ast.parse(f.read())
    except SyntaxError as e:
        return {**fact, "unparsed": e.msg}, []
    fact["imports"] = [import_fact(name, s) for name in imported_names(tree)]
    functions = [n for n in ast.walk(tree) if isinstance(n, FunctionNode)]
    return fact, [function_fact(path, f) for f in sorted(functions, key=lambda f: (f.lineno, f.col_offset))]


def judged(root: str) -> dict[str, list[str]]:
    """The files the tool's own check judges, relative to the project root, sorted: `paths` for jurisdiction and
    `own`, the ones that are this project's files on disk, for the caps. They are asked of the tool, so `p8b check`
    and `p8 check` can never judge different files. The tool is imported here and not started as a second
    program: it finds its project from the working directory, and the pack answers one request and ends."""
    os.chdir(root)
    sys.path.insert(0, TOOLS)
    try:
        from p8lib.check import own_files
        from p8lib.jurisdiction import tracked
        paths = tracked()
        return {"paths": sorted(paths), "own": sorted(own_files(paths))}
    except (ImportError, OSError, subprocess.CalledProcessError, SystemExit) as e:
        raise RuntimeError("the tool could not say which files its check judges: %s" % e)


def tests_in(root: str, path: str) -> int:
    """How many tests one file holds: its top-level test functions and the test methods of its test classes."""
    try:
        with open(os.path.join(root, path)) as f:
            body = ast.parse(f.read()).body
    except SyntaxError:
        return 0
    found = [x for x in body if isinstance(x, FunctionNode)]
    for c in body:
        if isinstance(c, ast.ClassDef) and c.name.startswith("Test"):
            found += [x for x in c.body if isinstance(x, FunctionNode)]
    return sum(f.name.startswith("test_") for f in found)


def test_facts(root: str, paths: list[str]) -> list[dict[str, object]]:
    """Every judged file pytest collects by its name, with the number of tests in it."""
    def collected(name: str) -> bool:
        return name.endswith(".py") and (name.startswith("test_") or name.endswith("_test.py"))
    return [{"path": p, "tests": tests_in(root, p)} for p in paths if collected(os.path.basename(p))]


def text_facts(root: str, paths: list[str]) -> list[dict[str, object]]:
    """Every judged text file with its number of lines. A file that is not UTF-8, or holds a zero byte, is not text."""
    found = []
    for p in paths:
        with open(os.path.join(root, p), "rb") as f:
            data = f.read()
        try:
            data.decode("utf-8")
        except UnicodeDecodeError:
            continue
        if b"\0" not in data:
            found.append({"path": p, "lines": data.count(b"\n") + (1 if data and not data.endswith(b"\n") else 0)})
    return found


def ocaml_function_facts(root: str, paths: list[str]) -> list[dict[str, object]]:
    """Every top-level function of the judged OCaml files, as the tool reads them, so the core judges the caps on
    length and branches over the same functions p8 check judges. OCaml types are the compiler's to judge, so every
    function is reported as typed. Test files are left out, as a package's tests are."""
    from p8lib.check.caps import ocaml_sources
    from p8lib.check.ocaml import functions
    found: list[dict[str, object]] = []
    for path in ocaml_sources(paths):
        with open(os.path.join(root, path), encoding="utf-8", errors="replace") as f:
            found += [{"file": path, "line": fn.line, "name": fn.name, "untyped": [], "return_typed": True,
                       "lines": fn.lines, "branches": fn.branches} for fn in functions(f.read())]
    return found


def source_order(fact: dict[str, object]) -> tuple[str, int]:
    """Where a function fact sits: its file, then its line."""
    path, line = fact["file"], fact["line"]
    return (path if isinstance(path, str) else ""), (line if isinstance(line, int) else 0)


def facts(req: dict) -> dict:
    root, package = req["project"]["root"], req["project"]["package"]
    tool("p8.py")
    found = judged(root)   # before any file fact: it puts the tool on the import path and chdirs to the project
    files, functions = [], ocaml_function_facts(root, found["own"])
    for path in source_files(root, package):
        fact, py = file_facts(root, path, req["schematic"])
        files.append(fact)
        functions += py
    return {"ok": True, "paths": found["paths"], "files": files, "tests": test_facts(root, found["own"]),
            "texts": text_facts(root, found["own"]), "functions": sorted(functions, key=source_order)}


def pytest(extra: list[str], root: str) -> subprocess.CompletedProcess:
    return run([sys.executable, "-m", "pytest", "-q", "-p", "no:cacheprovider", *extra, "tests"], root)


def test(req: dict) -> dict:
    r = pytest(["-rfE", "--tb=short"], req["project"]["root"])
    lines = r.stdout.strip().splitlines()
    if r.returncode not in (0, 1):
        raise RuntimeError("pytest ended with code %d: %s" % (r.returncode, (r.stderr.strip() or r.stdout.strip())[-400:]))
    counts = {k: 0 for k in ("passed", "failed", "skipped", "errors")}
    for n, word in re.findall(r"(\d+) (passed|failed|skipped|errors?)", lines[-1] if lines else ""):
        counts["errors" if word.startswith("error") else word] = int(n)
    failures = sorted(set(re.findall(r"^(?:FAILED|ERROR) (\S+)", r.stdout, re.M)))
    return {"ok": r.returncode == 0, **counts, "failures": failures, "tail": lines[-25:] if r.returncode else []}


def faults(req: dict) -> dict:
    root = req["project"]["root"]
    r = run([sys.executable, tool("plant_faults.py"), "--json"], root)
    if r.returncode:
        raise RuntimeError("plant_faults.py ended with code %d: %s" % (r.returncode, r.stderr.strip()[-400:]))
    planted = json.loads(r.stdout)["faults"]
    collected = pytest(["--collect-only"], root).stdout.splitlines()
    return {
        "ok": True,
        "faults": [{"module": p["file"], "kind": p["kind"], "line": p["line"], "killed_by": p["killed_by"]} for p in planted],
        "tests": sorted(l.strip() for l in collected if "::" in l),
    }


def main() -> int:
    verb = sys.argv[1] if len(sys.argv) > 1 else ""
    handlers = {"describe": describe, "facts": facts, "check": check, "test": test, "faults": faults}
    t0 = time.time()
    try:
        if verb not in handlers:
            raise RuntimeError("unknown verb %r. This pack answers: %s" % (verb, ", ".join(VERBS)))
        raw = sys.stdin.read()
        req = json.loads(raw) if raw.strip() else {}
        if verb != "describe" and req.get("protocol") != PROTOCOL:
            raise RuntimeError("the request speaks protocol %r, this pack speaks %d" % (req.get("protocol"), PROTOCOL))
        out = handlers[verb](req)
    except Exception as e:  # every failure is answered in the protocol, never as a traceback
        print(json.dumps({"error": str(e)}))
        return 2
    out["seconds"] = round(time.time() - t0, 3)
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
