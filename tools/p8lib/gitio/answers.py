"""Answers that Git would give, made from the one object reader with no start of Git: a tree listed, blobs shown, and a
commit written. Each is given only where it is plainly the same as Git's. Where it might not be, as with a name Git
would quote or an identity Git would tidy, the answer is None and Git is asked."""
from __future__ import annotations

import re, time

from p8lib.gitio.objects import FOLDER, Objects

PLAIN = re.compile(r'[ -!#-\[\]-~]*')  # a path Git prints as it is: printable ASCII with no quote and no backslash

KINDS = {FOLDER: "tree", "160000": "commit"}  # the kind of an entry by its mode; every other mode is a blob's

BY_PATH = re.compile(r"[^-\n][^\n]*:[^\n]*")  # a blob named as commit:path, never an option

STAMP = re.compile(r"\d{9,} [+-]\d{4}")  # a time as identity() writes it, in seconds Git reads as such

CRUD = ".,:;<>\"\\' \t\n"           # what Git trims from the ends of a name or an address, or refuses inside one

Answer = tuple[int, str]

def as_text(data: bytes) -> str:
    """What a Git command run with text=True would return for these bytes: UTF-8 with every line ending made \\n."""
    return data.decode().replace("\r\n", "\n").replace("\r", "\n")

def walked(o: Objects, tree: str, under: str) -> list[str] | None:
    """Every file below a tree as ls-tree -r --full-tree lists it, or None where a name would be quoted."""
    rows: list[str] = []
    for name, (mode, sha) in o.entries(tree).items():
        path = under + name
        below = walked(o, sha, path + "/") if mode == FOLDER else ["%06d %s %s\t%s" % (int(mode), KINDS.get(mode, "blob"), sha, path)]
        if below is None or not PLAIN.fullmatch(path):
            return None
        rows += below
    return rows

def listed(o: Objects, a: tuple[str, ...]) -> Answer | None:
    """ls-tree -r --full-tree of a commit or tree, and ls-tree --full-tree --name-only of one folder in it."""
    if a[:3] == ("ls-tree", "-r", "--full-tree") and len(a) == 4 and o.read(a[3] + "^{tree}"):
        rows = walked(o, a[3] + "^{tree}", "")
    elif a[:3] == ("ls-tree", "--full-tree", "--name-only") and len(a) == 5 and a[4].endswith("/") and o.read(a[3] + "^{tree}"):
        rows = [a[4] + name for name in o.entries("%s:%s" % (a[3], a[4][:-1]))]
        rows = rows if all(PLAIN.fullmatch(r) for r in rows) else None
    else:
        return None
    return None if rows is None else (0, "".join(r + "\n" for r in rows))

def contents(o: Objects, names: tuple[str, ...]) -> list[bytes]:
    """What each name holds, for each that is a blob."""
    found = [o.read(x) for x in names]
    return [f[2] for f in found if f and f[1] == "blob"]

def shown(o: Objects, a: tuple[str, ...]) -> Answer | None:
    """git show of one or more blobs named as commit:path: their contents one after the other."""
    names = a[1:] if a[0] == "show" and all(BY_PATH.fullmatch(x) for x in a[1:]) else ()
    held = contents(o, names)
    if not names or len(held) < len(names):
        return None
    try:
        return 0, "".join(as_text(data) for data in held)
    except UnicodeDecodeError:
        return None

def told(o: Objects, a: tuple[str, ...]) -> Answer | None:
    """The status and the answer of one git command that the reader gives, or None when Git must be started."""
    return listed(o, a) or shown(o, a) or o.told(a)

def person(env: dict[str, str], role: str) -> bytes | None:
    """One author or committer line's value from the environment identity() writes, or None where Git would decide."""
    name, mail, when = env.get("GIT_%s_NAME" % role), env.get("GIT_%s_EMAIL" % role), env.get("GIT_%s_DATE" % role)
    if not name or not mail or any(c in CRUD for c in name[0] + name[-1] + mail[0] + mail[-1]) or any(c in "<>\n" for c in name + mail):
        return None
    if when is None:
        when = "%d %s" % (time.time(), time.strftime("%z"))
    return ("%s <%s> %s" % (name, mail, when)).encode() if STAMP.fullmatch(when) else None

def parts(a: tuple[str, ...]) -> tuple[list[str], list[str]] | None:
    """The parents and the messages of commit-tree TREE [-p PARENT]... -m MESSAGE..., or None for any other form."""
    pairs = list(zip(a[2::2], a[3::2]))
    if a[0] != "commit-tree" or len(a) % 2 or {flag for flag, _ in pairs} - {"-p", "-m"}:
        return None
    said = [m for flag, m in pairs if flag == "-m"]
    return ([p for flag, p in pairs if flag == "-p"], said) if said and all(said) else None

def commits(o: Objects, names: list[str]) -> list[str] | None:
    """The hash of each name, or None unless each is a commit and none is named twice, which Git would drop."""
    found = [o.read(n) for n in names]
    hashes = [f[0] for f in found if f and f[1] == "commit"]
    return hashes if len(set(hashes)) == len(names) else None

def made(o: Objects, a: tuple[str, ...], env: dict[str, str]) -> Answer | None:
    """git commit-tree TREE [-p PARENT]... -m MESSAGE... written here as Git writes it, or None where Git must."""
    asked = parts(a)
    tree, parents = (o.read(a[1]), commits(o, asked[0])) if asked else (None, None)
    who, by = person(env, "AUTHOR"), person(env, "COMMITTER")
    if not (asked and tree and tree[1] == "tree" and parents is not None and who and by):
        return None
    head = [b"tree " + tree[0].encode()] + [b"parent " + p.encode() for p in parents]
    message = "\n".join(m if m.endswith("\n") else m + "\n" for m in asked[1])
    body = b"\n".join(head + [b"author " + who, b"committer " + by]) + b"\n\n" + message.encode()
    return 0, o.write("commit", body) + "\n"
