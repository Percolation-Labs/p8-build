"""A module's contract, read at the edge of a put: whether a changed file changes what the module promises others.

The contract of a module is its interface: the .mli files of an OCaml module, and the public names a Python module
exports. A change behind it needs only the file's lease. A name changed or removed is a contract change and needs
the module's contract lease. A name only added breaks nobody who uses the old ones, so it is not one."""
from __future__ import annotations

import ast, os, re

from p8lib.gitio import ROOT
from p8lib.jurisdiction import module_of_path

Names = dict[str, str]  # each public name, with what it promises: its signature as written

def read(path: str) -> str | None:
    """The text of a file, None when there is no file."""
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()

MLI_ITEM = re.compile(r"^(val|type|exception|module|external)\s+(?:nonrec\s+)?(?:'?\w+\s+|\([^)]*\)\s+)*?([a-z_][\w']*)", re.M)

def mli_names(text: str) -> Names:
    """Every value, type, exception and module an .mli declares, with its declaration, comments left out, spaces
    folded, so a change to a doc comment is no change to the contract."""
    bare = re.sub(r"\(\*.*?\*\)", "", text, flags=re.S)
    starts = list(MLI_ITEM.finditer(bare))
    out: Names = {}
    for i, m in enumerate(starts):
        end = starts[i + 1].start() if i + 1 < len(starts) else len(bare)
        out["%s %s" % (m.group(1), m.group(2))] = " ".join(bare[m.start():end].split())
    return out

def signature(node: ast.AST) -> str:
    """What a public Python name promises: a function's arguments and return, a class's bases, a name's kind."""
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        return "def(%s)%s" % (ast.unparse(node.args), " -> " + ast.unparse(node.returns) if node.returns else "")
    if isinstance(node, ast.ClassDef):
        return "class(%s)" % ", ".join(ast.unparse(b) for b in node.bases)
    return "name"

def assigned(node: ast.AST) -> list[str]:
    """The names a top-level assignment binds."""
    if isinstance(node, ast.Assign):
        return [t.id for t in node.targets if isinstance(t, ast.Name)]
    if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
        return [node.target.id]
    return []

def py_names(text: str) -> Names:
    """Every public top-level name a Python file binds, with its signature. A file that does not parse promises
    nothing readable, so it is read as promising one name that any change breaks."""
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return {"<unparsed>": text}
    out: Names = {}
    for node in tree.body:
        named = [node.name] if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) else assigned(node)
        out.update({n: signature(node) for n in named if not n.startswith("_")})
    return out

def names(path: str, text: str) -> Names | None:
    """The public names of a contract file, None for a file that is no part of a contract."""
    if path.endswith(".mli"):
        return mli_names(text)
    if path.endswith(".py"):
        return py_names(text)
    return None

def broken(before: Names, after: Names) -> list[str]:
    """The names a change removed or changed. Names it only added are left out: nobody used them yet."""
    return sorted(n for n, sig in before.items() if after.get(n) != sig)

def changes_contract(path: str, scratch: str) -> bool:
    """Whether the copy of a file in the scratch space changes its module's contract against the shared file."""
    old, new = read(os.path.join(ROOT, path)), read(os.path.join(scratch, path))
    if old is None:
        return False  # a new file adds names only
    before = names(path, old)
    return before is not None and bool(broken(before, names(path, new or "") or {}))

def contracts_changed(bases: dict[str, str | None], scratch: str) -> list[str]:
    """The modules whose contract the open files of a card change, each once, in the order of the files."""
    found = (module_of_path(p) for p in sorted(bases) if changes_contract(p, scratch))
    return list(dict.fromkeys(m for m in found if m is not None))
