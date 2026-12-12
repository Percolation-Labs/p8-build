"""Objects without a start of Git for each: one git process reads every object and ref a command asks about, and a blob
or a tree is written here. One event on the board asks for some twenty of them, and a start of Git costs more than
anything it then does for such a question."""
from __future__ import annotations

import hashlib, os, subprocess, sys, tempfile, zlib
from dataclasses import dataclass, field

Entries = dict[str, tuple[str, str]]  # a tree: the mode and the hash of each entry, by name

FOLDER = "40000"                  # the mode of an entry that is itself a tree

def in_order(held: Entries) -> bytes:
    """A tree as Git writes it: its entries sorted by name, where a folder sorts as if its name ended in a slash."""
    rows = sorted(held.items(), key=lambda e: os.fsencode(e[0]) + (b"/" if e[1][0] == FOLDER else b""))
    return b"".join(b"%s %s\0" % (mode.encode(), os.fsencode(name)) + bytes.fromhex(sha) for name, (mode, sha) in rows)

@dataclass
class Objects:
    """The objects of one repository for as long as one command runs. Nothing read is kept here: the process beside it
    looks a ref up again each time it is asked, so what another agent wrote a moment ago is seen."""
    root: str
    store: str                    # the folder Git keeps its objects in
    started: list[subprocess.Popen[bytes]] = field(default_factory=list)  # the one reader, from the first question on

    def reader(self) -> subprocess.Popen[bytes]:
        """The git process that answers. It ends when its input closes, which is when this process ends."""
        if not self.started or self.started[-1].poll() is not None:
            self.started[:] = [subprocess.Popen(["git", "cat-file", "--batch"], cwd=self.root, stdin=subprocess.PIPE,
                                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)]
        return self.started[-1]

    def read(self, name: str) -> tuple[str, str, bytes] | None:
        """The hash, the kind and the content of what a name stands for: a hash, a ref, or commit:path. None when there
        is no such object. Any other answer stops the tool, since what follows it could be read as the answer to the next."""
        p = self.reader()
        assert p.stdin and p.stdout
        p.stdin.write(name.encode() + b"\n"); p.stdin.flush()
        said = p.stdout.readline()
        if said == name.encode() + b" missing\n":
            return None
        parts = said.split()
        if len(parts) != 3 or not parts[2].isdigit():
            p.kill()
            sys.exit("p8: git cat-file --batch said %r of %s" % (said.decode(errors="replace"), name))
        data = p.stdout.read(int(parts[2]) + 1)[:-1]
        return parts[0].decode(), parts[1].decode(), data

    def write(self, kind: str, data: bytes) -> str:
        """Keep one object as Git keeps a loose one: whole beside its place, then renamed into it. Its hash."""
        whole = b"%s %d\0" % (kind.encode(), len(data)) + data
        sha = hashlib.sha1(whole).hexdigest()
        path = os.path.join(self.store, sha[:2], sha[2:])
        try:
            os.utime(path)  # as Git does, so that no prune takes an old object that is wanted again
            return sha
        except OSError:
            pass  # it is not there yet, or it is another user's and is written again
        os.makedirs(os.path.dirname(path), exist_ok=True)
        fd, beside = tempfile.mkstemp(prefix="tmp_obj_", dir=os.path.dirname(path))
        with os.fdopen(fd, "wb") as f:
            f.write(zlib.compress(whole, 1)); f.flush()
            os.fsync(f.fileno())
        os.chmod(beside, 0o444)
        os.replace(beside, path)
        return sha

    def entries(self, tree: str) -> Entries:
        """What a tree, named by its hash or as commit:folder, holds directly. Nothing when there is no such tree."""
        found = self.read(tree)
        out: Entries = {}
        data, at = found[2] if found and found[1] == "tree" else b"", 0
        while at < len(data):
            end = data.index(b"\0", at)
            mode, name = data[at:end].split(b" ", 1)
            out[os.fsdecode(name)] = (mode.decode(), data[end + 1:end + 21].hex())
            at = end + 21
        return out

    def changed(self, tree: str | None, files: dict[str, str]) -> str:
        """The tree with these files put in it, each a path and its blob. A folder no file lies in is not read.
        A tree that cannot be read stops the tool: written as an empty one, it would lose everything it holds."""
        if tree and self.read(tree) is None:
            sys.exit("p8: the tree %s cannot be read, so nothing was written" % tree)
        held = self.entries(tree) if tree else {}
        inside: dict[str, dict[str, str]] = {}
        for path, sha in files.items():
            top, _, rest = path.partition("/")
            if rest:
                inside.setdefault(top, {})[rest] = sha
            else:
                held[top] = ("100644", sha)
        for top, under in inside.items():
            had = held.get(top)
            held[top] = (FOLDER, self.changed(had[1] if had and had[0] == FOLDER else None, under))
        return self.write("tree", in_order(held))

    def told(self, a: tuple[str, ...]) -> tuple[int, str] | None:
        """The status and the answer of one git command that needs no start of Git, or None when it does: where a name
        points, what a blob or a commit says, and the log of a ref that is not there."""
        how, name = a[:-1], a[-1]
        asks = how in (("rev-parse", "-q", "--verify"), ("cat-file", "-p")) or (a[0] == "log" and name.startswith("refs/"))
        if not asks or "\n" in name:  # the reader takes one name on a line
            return None
        found = self.read(name)
        if a[0] == "rev-parse":
            return (0, found[0] + "\n") if found else (1, "")
        if a[0] == "log":
            return None if found else (128, "")
        return (0, found[2].decode().replace("\r\n", "\n")) if found and found[1] in ("blob", "commit") else None
