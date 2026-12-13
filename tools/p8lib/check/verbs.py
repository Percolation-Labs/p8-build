"""What the code of one Python file writes, read with no model: the .json files it opens to write, puts, moves or
copies onto, or records a need on. An edge says what a module does to a thing it does not own, so an edge drawn as a
read from a module whose code writes the thing is a drawing that lies, and the check judges the verb by what is here.

A name is followed to what it was bound to, in its function or at the top of the file, so a path built in one line
and written in the next is seen. A path that comes from another file is not, and then the edge is taken as drawn.
"""
from __future__ import annotations

import ast

from p8lib.check.mentions import FILE

Bound = dict[str, set[str]]      # each name with the .json files its value names

MODES = set("wax+")              # an open in any of these modes writes the file
MOVES = {("os", "replace"): 1, ("os", "rename"): 1, ("shutil", "copyfile"): 1, ("shutil", "copy"): 1, ("shutil", "copy2"): 1, ("shutil", "move"): 1}

def named(node: ast.AST, bound: Bound) -> set[str]:
    """The .json files an expression names: its string literals, and what the names in it were bound to."""
    out: set[str] = set()
    for n in ast.walk(node):
        if isinstance(n, ast.Constant) and isinstance(n.value, str):
            out |= {m.group(1).lstrip(".") for m in [FILE.match(n.value)] if m}
        elif isinstance(n, ast.Name):
            out |= bound.get(n.id, set())
    return out

def bindings(nodes: list[ast.AST], outer: Bound) -> Bound:
    """Every name assigned in these statements, over the names of the scope around them, followed until nothing more
    is learnt."""
    pairs = [(t.id, n.value) for s in nodes for n in ast.walk(s) if isinstance(n, ast.Assign) for t in n.targets if isinstance(t, ast.Name)]
    bound = {k: set(v) for k, v in outer.items()}
    grew = True
    while grew:
        grew = False
        for name, value in pairs:
            new = named(value, bound) - bound.get(name, set())
            bound.setdefault(name, set()).update(new)
            grew = grew or bool(new)
    return bound

def opened_to_write(call: ast.Call) -> bool:
    """Whether a call to open asks for a mode that writes."""
    mode = call.args[1] if len(call.args) > 1 else next((k.value for k in call.keywords if k.arg == "mode"), None)
    return isinstance(mode, ast.Constant) and isinstance(mode.value, str) and bool(set(mode.value) & MODES)

def called_by_name(call: ast.Call, name: str) -> list[ast.AST]:
    """What a call of a bare function writes: open in a mode that writes, put_file, or a need recorded on a file."""
    if name == "open":
        return call.args[:1] if opened_to_write(call) else []
    if name == "put_file":
        return call.args[:1]
    if name == "event" and call.args and getattr(call.args[0], "value", None) == "need":
        return [k.value for k in call.keywords if k.arg == "path"]  # a need on a file asks for it to be changed
    return []

def written_by(call: ast.Call) -> list[ast.AST]:
    """The parts of one call that name what it writes, or none when the call writes nothing."""
    f = call.func
    if isinstance(f, ast.Name):
        return called_by_name(call, f.id)
    if isinstance(f, ast.Attribute) and f.attr in ("write_text", "write_bytes"):
        return [f.value]
    at = MOVES.get((f.value.id, f.attr)) if isinstance(f, ast.Attribute) and isinstance(f.value, ast.Name) else None
    return call.args[at:at + 1] if at is not None else []

def writes(tree: ast.Module) -> set[str]:
    """The .json files one parsed Python file writes, each function judged with its own names over the file's."""
    top = [s for s in tree.body if not isinstance(s, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef))]
    file_wide = bindings(top, {})
    scopes = [(top, file_wide)] + [([fn], bindings([fn], file_wide)) for fn in ast.walk(tree) if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef))]
    return {name for nodes, bound in scopes for s in nodes for n in ast.walk(s) if isinstance(n, ast.Call)
            for part in written_by(n) for name in named(part, bound)}
