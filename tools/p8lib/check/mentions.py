"""What the code of one file says about the things outside it, read with no model: the refs, files, settings,
environment variables and commands it names. The check matches these against the schematic's things and edges.

A mention is (kind, name), the thing's id being "<kind> <name>". Python is read through its syntax tree, OCaml through
its string literals with comments left out. A docstring or a comment names nothing.
"""
from __future__ import annotations

import ast, os, re

Mention = tuple[str, str]        # (kind, name): ("ref", "p8-board")
Literal = tuple[int, str]        # a string literal with the line it is on

REF = re.compile(r"refs/(?:heads|remotes/origin)/([A-Za-z0-9._-]+)")
FILE = re.compile(r"^(?:.*/)?(\.?[A-Za-z0-9_][A-Za-z0-9_.-]*\.jsonl?)$")
ENV_ML = re.compile(r'(?:Sys\.getenv(?:_opt)?|Unix\.putenv)\s+"([A-Z][A-Z0-9_]*)"')
ENVIRON = ("get", "setdefault", "pop")
CHAR = re.compile(r"'(?:\\.[^']*|[^\\'])'")   # a character literal, '"' among them, which opens no string

TOKEN = re.compile(r'\(\*|\*\)|\{\|.*?\|\}|' + CHAR.pattern + r'|"(?:\\.|[^"\\])*"', re.S)

def ocaml_literals(text: str) -> tuple[list[Literal], str]:
    """The string literals of OCaml source with their lines, and the source with its comments left out. A quoted
    string {|...|} and a character literal are skipped whole, so a quote inside one opens nothing."""
    out: list[Literal] = []
    marks: list[int] = []        # where each comment at the top level opens, then where it closes
    depth = 0
    for m in TOKEN.finditer(text):
        tok = m.group(0)
        new = depth + (tok == "(*") - (tok == "*)" and depth > 0)
        if (depth == 0) != (new == 0):
            marks.append(m.end() if depth else m.start())
        elif depth == 0 and tok.startswith('"'):
            out.append((text.count("\n", 0, m.start()) + 1, bytes(tok[1:-1], "utf-8").decode("unicode_escape", "replace")))
        depth = new
    marks += [len(text)] * (len(marks) % 2)
    keep = zip([0] + marks[1::2], marks[0::2] + [len(text)])
    return out, "".join(text[a:b] for a, b in keep)

def environ(node: ast.AST) -> bool:
    """Whether a node is os.environ."""
    return isinstance(node, ast.Attribute) and node.attr == "environ" and isinstance(node.value, ast.Name) and node.value.id == "os"

def env_call(f: ast.AST, node: ast.Call) -> list[str]:
    """The environment variables one call reads or sets by a literal name: os.environ.get, os.getenv and the like,
    or dict(os.environ, NAME=...)."""
    named = [str(a.value) for a in node.args[:1] if isinstance(a, ast.Constant)]
    if isinstance(f, ast.Attribute) and f.attr in ENVIRON and environ(f.value):
        return named
    if isinstance(f, ast.Attribute) and f.attr in ("getenv", "putenv") and isinstance(f.value, ast.Name) and f.value.id == "os":
        return named
    if isinstance(f, ast.Name) and f.id == "dict" and node.args and environ(node.args[0]):
        return [k.arg for k in node.keywords if k.arg]
    return []

def env_of(node: ast.AST) -> list[str]:
    """The environment variables one node of Python reads or sets by a literal name."""
    if isinstance(node, ast.Subscript) and environ(node.value) and isinstance(node.slice, ast.Constant):
        return [str(node.slice.value)]
    return env_call(node.func, node) if isinstance(node, ast.Call) else []

def python_literals(tree: ast.Module) -> list[Literal]:
    """The string literals of Python source with their lines, its docstrings left out."""
    docs = {id(n.value) for n in ast.walk(tree) if isinstance(n, ast.Expr) and isinstance(n.value, ast.Constant)}
    return [(n.lineno, n.value) for n in ast.walk(tree) if isinstance(n, ast.Constant) and isinstance(n.value, str) and id(n) not in docs]

def paired(literals: list[Literal], key: str, window: int) -> bool:
    """Whether a setting's section and then its key are named apart, the key at most window lines after the section,
    as code that reads the settings file itself does."""
    section, name = key.split(".", 1)
    return any(0 <= n - m <= window for n, s in literals if s == name for m, x in literals if x == section)

def literal_mentions(lines: list[Literal], settings: list[str], commands: list[str], window: int) -> set[Mention]:
    """What a file's literals name: refs, .json files, settings (by their full key, or by section and key on one line)
    and the commands of the project."""
    literals = [s for _, s in lines]
    found = {("ref", m) for s in literals for m in REF.findall(s)}
    found |= {("file", m.group(1).lstrip(".")) for s in literals for m in [FILE.match(s)] if m}
    words = set(literals)
    found |= {("setting", k) for k in settings if k in words or paired(lines, k, window)}
    found |= {("command", c) for c in commands for s in literals if s == c or s.endswith("/" + c)}
    return found

def mentions(root: str, rel: str, settings: list[str], commands: list[str], refs: set[str]) -> set[Mention]:
    """Everything one Python or OCaml file names. A bare literal that is the name of a ref the project names
    elsewhere as refs/... counts as that ref when the name is not a plain word, as p8-good is and main is not."""
    with open(os.path.join(root, rel), encoding="utf-8") as f:
        text = f.read()
    if rel.endswith(".py"):
        tree = ast.parse(text)
        literals = python_literals(tree)
        env = {("env", e) for n in ast.walk(tree) for e in env_of(n)}
    else:
        literals, code = ocaml_literals(text)
        env = {("env", e) for e in ENV_ML.findall(code)}
    bare = {("ref", s) for _, s in literals if s in refs and not s.isalpha()}
    window = 0 if rel.endswith(".py") else 10  # OCaml reads a section once and its keys in the lines after it
    return literal_mentions(literals, settings, commands, window) | env | bare
