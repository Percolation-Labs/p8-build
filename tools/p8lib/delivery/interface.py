"""Surface detection: which modules a change gave a new face to, so a delivery owes their users' stories and no others.

A module's users can break only through what it shows them. An OCaml module shows its .mli; a Python file shows its
public top-level names, the arguments of its public functions and methods, and the values of its public constants.
A change that leaves all of that as it was owes its own module's tests and stories, and the users' stories are left to
the trunk build, which runs everything and records any escape. A file that is neither code nor a note (a script, a
JSON file, a types file, a page) is taken as part of the face, and so is a file added or removed.
"""
from __future__ import annotations

import ast
from typing import Callable

NOT_FACE = (".md",)   # notes for people, which no user of a module runs

def py_face(text: str) -> str | None:
    """What a Python file shows its users, as one comparable text. None when it does not parse."""
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return None
    return "\n".join(shown(n) for n in tree.body if shown(n))

def public(name: str) -> bool:
    """A name a user may reach: not private, or a dunder."""
    return not name.startswith("_") or (name.startswith("__") and name.endswith("__"))

def shown(node: ast.stmt) -> str:
    """The face of one top-level statement: a public def's name and arguments, a public class's bases and public
    methods, a public name's value, and what is imported, since a package re-exports by importing."""
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and public(node.name):
        return "def %s(%s)" % (node.name, ast.dump(node.args))
    if isinstance(node, ast.ClassDef) and public(node.name):
        inner = [shown(n) for n in node.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.AnnAssign))]
        return "class %s(%s): %s" % (node.name, ast.dump(ast.Tuple(node.bases)), "; ".join(i for i in inner if i))
    if isinstance(node, (ast.Import, ast.ImportFrom)):
        return ast.dump(node)
    return named(node)

def named(node: ast.stmt) -> str:
    """The face of a top-level assignment: each public name with its annotation or its value."""
    if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) and public(node.target.id):
        return "%s: %s" % (node.target.id, ast.dump(node.annotation))
    if not isinstance(node, ast.Assign):
        return ""
    names = [t.id for t in node.targets if isinstance(t, ast.Name) and public(t.id)]
    return "%s = %s" % (",".join(names), ast.dump(node.value)) if names else ""

def face_moved(path: str, before: str | None, after: str | None, others: set[str]) -> bool:
    """Whether a change to one file can be seen by the users of its module. before and after are its text, None
    where the file is absent; others are every path the commit holds, to find an .ml's .mli."""
    if path.endswith(NOT_FACE):
        return False
    if before is None or after is None:
        return True
    if path.endswith(".ml"):
        return path + "i" not in others
    if path.endswith(".py"):
        a, b = py_face(before), py_face(after)
        return a is None or b is None or a != b
    return True

def faces(changed: list[str], module_of: dict[str, str], read: Callable[[str, str], str | None], others: set[str]) -> set[str]:
    """The modules whose face a change moved. read(path, side) gives a file's text before ('base') or after
    ('head'), or None."""
    return {module_of[p] for p in changed if p in module_of and face_moved(p, read(p, "base"), read(p, "head"), others)}
