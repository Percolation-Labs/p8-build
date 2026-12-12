"""Plant one small fault at a time in the built code and record which tests catch it. No model involved.

Runs on a temporary copy, so the working directory is never touched. Python is run with -B so that no
stale bytecode from one planted fault can be reused for the next. Usage, from inside a project: python3 <p8-build>/tools/plant_faults.py"""
import ast, copy, json, os, re, subprocess, sys
import shutil, tempfile
SRC = os.getcwd()
while not os.path.exists(os.path.join(SRC, ".p8", "schematic.json")):
    if os.path.dirname(SRC) == SRC:
        sys.exit("plant_faults: run from inside a project")
    SRC = os.path.dirname(SRC)
_S = json.load(open(os.path.join(SRC, ".p8", "schematic.json")))
PKG = _S["package"]
ROOT = tempfile.mkdtemp(prefix="p8-faults-")
for d in (PKG, "fakes", "tests"):
    shutil.copytree(os.path.join(SRC, d), os.path.join(ROOT, d), ignore=shutil.ignore_patterns("__pycache__", ".pytest_cache"))
FILES = ["%s/%s/_impl/__init__.py" % (PKG, c["module"]) for c in _S["cards"]]
CMP = {ast.Lt: ast.LtE, ast.LtE: ast.Lt, ast.Gt: ast.GtE, ast.GtE: ast.Gt, ast.Eq: ast.NotEq, ast.NotEq: ast.Eq,
       ast.Is: ast.IsNot, ast.IsNot: ast.Is, ast.In: ast.NotIn, ast.NotIn: ast.In}

def sites(tree):
    out = []
    doc = set()
    for n in ast.walk(tree):
        if isinstance(n, (ast.FunctionDef, ast.ClassDef, ast.Module)) and n.body and isinstance(n.body[0], ast.Expr) and isinstance(n.body[0].value, ast.Constant):
            doc.add(id(n.body[0].value))
    for n in ast.walk(tree):
        if isinstance(n, ast.Compare) and type(n.ops[0]) in CMP: out.append((n, "cmp"))
        elif isinstance(n, ast.BinOp) and isinstance(n.op, (ast.Add, ast.Sub)): out.append((n, "arith"))
        elif isinstance(n, ast.BoolOp): out.append((n, "bool"))
        elif isinstance(n, ast.UnaryOp) and isinstance(n.op, ast.Not): out.append((n, "not"))
        elif isinstance(n, ast.If): out.append((n, "if"))
        elif isinstance(n, ast.Return) and n.value is not None and not (isinstance(n.value, ast.Constant) and n.value.value is None): out.append((n, "return"))
        elif isinstance(n, ast.Raise): out.append((n, "raise"))
        elif isinstance(n, ast.Expr) and isinstance(n.value, ast.Call): out.append((n, "call"))
        elif isinstance(n, ast.Constant) and id(n) not in doc:
            if isinstance(n.value, bool) or (isinstance(n.value, int)) or (isinstance(n.value, str) and n.value): out.append((n, "const"))
    return out

def apply(n, kind):
    if kind == "cmp": n.ops[0] = CMP[type(n.ops[0])]()
    elif kind == "arith": n.op = ast.Sub() if isinstance(n.op, ast.Add) else ast.Add()
    elif kind == "bool": n.op = ast.Or() if isinstance(n.op, ast.And) else ast.And()
    elif kind == "not": n.op = ast.UAdd(); n.operand = ast.Call(ast.Name("bool", ast.Load()), [n.operand], [])
    elif kind == "if": n.test = ast.UnaryOp(ast.Not(), n.test)
    elif kind == "return": n.value = ast.Constant(None)
    elif kind in ("raise", "call"):
        p = ast.Pass(); n.__class__ = ast.Pass; n.__dict__.clear(); n.__dict__.update(lineno=0, col_offset=0)
    elif kind == "const":
        n.value = (not n.value) if isinstance(n.value, bool) else (n.value + 1 if isinstance(n.value, int) else "")

def run():
    try:
        r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "--tb=no", "-p", "no:cacheprovider", "-rfE", "tests"],
                           cwd=ROOT, capture_output=True, text=True, timeout=20)
    except subprocess.TimeoutExpired:
        return None
    return sorted(set(re.findall(r"^(?:FAILED|ERROR) (\S+)", r.stdout, re.M)))

base = run()
assert base == [], base
results = []
for f in FILES:
    path = os.path.join(ROOT, f)
    src = open(path).read()
    n_sites = len(sites(ast.parse(src)))
    for i in range(n_sites):
        tree = ast.parse(src)
        node, kind = sites(tree)[i]
        line = getattr(node, "lineno", 0)
        apply(node, kind)
        try:
            new = ast.unparse(ast.fix_missing_locations(tree))
        except Exception:
            continue
        open(path, "w").write(new)
        failed = run()
        results.append({"file": f.split("/")[1], "kind": kind, "line": line, "killed_by": failed if failed is not None else ["TIMEOUT"]})
    open(path, "w").write(src)
gitdir = subprocess.run(["git", "rev-parse", "--absolute-git-dir"], capture_output=True, text=True).stdout.strip()
os.makedirs(os.path.join(gitdir, "p8"), exist_ok=True)
out = os.path.join(gitdir, "p8", "faults.json")
json.dump(results, open(out, "w"))
for r in results:
    if not r["killed_by"]:
        print("uncaught  %-9s line %-4d %s" % (r["file"], r["line"], r["kind"]))
print("%d faults planted, %d caught. Details in %s" % (len(results), sum(bool(r["killed_by"]) for r in results), out))
shutil.rmtree(ROOT)
