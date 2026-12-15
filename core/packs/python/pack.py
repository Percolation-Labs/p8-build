#!/usr/bin/env python3
"""The Python language pack for the P8 Build core. See core/PROTOCOL.md.

Called as `pack.py <verb>` with one JSON request on standard input. Answers with one JSON object on
standard output.
  facts   -> what is true of the Python files it is given, read with ast. It judges nothing
  test    -> pytest
  found   -> the files a new project or its added modules start with, and what the first build would lack
  faces   -> the operations each module's interface offers
"""
import ast, json, os, re, subprocess, sys, time

PROTOCOL = 1
VERBS = ["describe", "facts", "test", "found", "faces"]


def run(args: list[str], cwd: str) -> subprocess.CompletedProcess:
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, env=env)


def describe(req: dict) -> dict:
    return {"ok": True, "pack": "python", "protocol": PROTOCOL, "verbs": VERBS}


BRANCHES = (ast.If, ast.For, ast.While, ast.Try, ast.With, ast.BoolOp, ast.IfExp, ast.ExceptHandler, ast.comprehension)
FUNCTIONS = (ast.FunctionDef, ast.AsyncFunctionDef)
FunctionNode = ast.FunctionDef | ast.AsyncFunctionDef


def named_path(root: str, package: str, name: str) -> str | None:
    """The file of the project a dotted import names, or the folder when it names one, or None for an import from
    outside. A name is read from the project root when it begins with the package, and from the package folder when it
    begins with something the package holds, as a tool does whose own code sits there."""
    head, path = name.split(".")[0], name.replace(".", "/")
    if head != package:
        inside = os.path.join(root, package, head)
        if not (os.path.isdir(inside) or os.path.isfile(inside + ".py")):
            return None
        path = package + "/" + path
    return path + ".py" if path.endswith("/interface") or os.path.isfile(os.path.join(root, path + ".py")) else path


def imports(tree: ast.Module, root: str, package: str) -> list[dict[str, object]]:
    """The absolute imports in the order of the source. A relative import names no module the schematic draws."""
    found: list[tuple[int, int, str]] = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            found += [(node.lineno, node.col_offset, n.name) for n in node.names]
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            found.append((node.lineno, node.col_offset, node.module))
    return [{"name": name, "path": named_path(root, package, name), "fake": name.split(".")[0] == "fakes"}
            for _, _, name in sorted(found, key=lambda f: f[:2])]


def function(f: FunctionNode) -> dict[str, object]:
    a = f.args
    params = a.posonlyargs + a.args + a.kwonlyargs + [x for x in (a.vararg, a.kwarg) if x]
    return {"line": f.lineno, "name": f.name,
            "untyped": [x.arg for x in params if x.annotation is None and x.arg not in ("self", "cls")],
            "return_typed": f.returns is not None,
            "lines": (f.end_lineno or f.lineno) - f.lineno + 1,
            "branches": sum(isinstance(n, BRANCHES) for n in ast.walk(f))}


def signature(node: ast.AST) -> str:
    """What a public name promises: a function's arguments and return, a class's bases, a name's kind."""
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        return "def(%s)%s" % (ast.unparse(node.args), " -> " + ast.unparse(node.returns) if node.returns else "")
    return "class(%s)" % ", ".join(ast.unparse(b) for b in node.bases) if isinstance(node, ast.ClassDef) else "name"


def promises(tree: ast.Module) -> dict[str, str]:
    """Every public top-level name the file binds, with its signature: a contract, which a change may break."""
    out: dict[str, str] = {}
    for node in tree.body:
        named = [node.name] if isinstance(node, FUNCTIONS + (ast.ClassDef,)) else (
            [t.id for t in node.targets if isinstance(t, ast.Name)] if isinstance(node, ast.Assign) else
            [node.target.id] if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) else [])
        out.update({n: signature(node) for n in named if not n.startswith("_")})
    return out


def tests(path: str, tree: ast.Module) -> int:
    """How many tests pytest finds in a file: none when its name is not one pytest collects, and otherwise its
    top-level test functions and the test methods of its test classes."""
    name = os.path.basename(path)
    if not (name.startswith("test_") or name.endswith("_test.py")):
        return 0
    classes = [c for c in tree.body if isinstance(c, ast.ClassDef) and c.name.startswith("Test")]
    return sum(isinstance(x, FUNCTIONS) and x.name.startswith("test_") for body in [tree.body, *(c.body for c in classes)] for x in body)


def literals(tree: ast.Module) -> list[tuple[int, str]]:
    """The string literals with their lines, the docstrings left out."""
    docs = {id(n.value) for n in ast.walk(tree) if isinstance(n, ast.Expr) and isinstance(n.value, ast.Constant)}
    return [(n.lineno, n.value.encode("utf-8", "replace").decode()) for n in ast.walk(tree)
            if isinstance(n, ast.Constant) and isinstance(n.value, str) and id(n) not in docs]


def environment(node: ast.AST) -> list[str]:
    """The environment variables one node reads or sets by a literal name: os.environ[NAME], os.environ.get and its
    like, os.getenv, os.putenv, or dict(os.environ, NAME=...)."""
    if isinstance(node, ast.Subscript):
        return [node.slice.value] if ast.unparse(node.value) == "os.environ" and isinstance(node.slice, ast.Constant) else []
    if not isinstance(node, ast.Call):
        return []
    called = ast.unparse(node.func)
    if called in ("os.environ.get", "os.environ.setdefault", "os.environ.pop", "os.getenv", "os.putenv"):
        return [a.value for a in node.args[:1] if isinstance(a, ast.Constant)]
    of_environ = called == "dict" and node.args and ast.unparse(node.args[0]) == "os.environ"
    return [k.arg for k in node.keywords if k.arg] if of_environ else []


def file_facts(root: str, package: str, path: str) -> dict[str, object]:
    fact: dict[str, object] = {"path": path, "unparsed": None, "imports": [], "tests": 0, "functions": [], "literals": [], "env": [], "said": ""}
    try:
        with open(os.path.join(root, path), "rb") as f:
            data = f.read()
        tree = ast.parse(data)
    except (SyntaxError, ValueError) as e:  # a file that does not parse promises nothing readable: any change breaks it
        return {**fact, "unparsed": getattr(e, "msg", str(e)), "promises": {"<unparsed>": data.decode("utf-8", "replace")}}
    functions = sorted((n for n in ast.walk(tree) if isinstance(n, FUNCTIONS)), key=lambda f: (f.lineno, f.col_offset))
    return {**fact, "imports": imports(tree, root, package), "tests": tests(path, tree), "functions": [function(f) for f in functions],
            "literals": literals(tree), "promises": promises(tree), "env": [e for n in ast.walk(tree) for e in environment(n)],
            "said": "\n".join(ast.get_docstring(f) or "" for f in functions).encode("utf-8", "replace").decode()}


def facts(req: dict) -> dict:
    project = req["project"]
    return {"ok": True, "files": [file_facts(project["root"], project["package"], path) for path in req["files"]]}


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


def found(req: dict) -> dict:
    import founding  # beside this file
    project = req["project"]
    return {"ok": True, "files": founding.files(project["package"], req.get("new", ""), req["modules"]), "missing": founding.missing() if req.get("new") else []}


def faces(req: dict) -> dict:
    import founding
    return {"ok": True, "faces": founding.faces(req["project"]["root"], req["project"]["package"], req["modules"])}


def main() -> int:
    verb = sys.argv[1] if len(sys.argv) > 1 else ""
    handlers = {"describe": describe, "facts": facts, "test": test, "found": found, "faces": faces}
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
