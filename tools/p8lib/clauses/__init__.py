"""Clauses: read from the commit messages of the trunk, oldest first."""
from __future__ import annotations


from p8lib.gitio import Args, git

Clause = dict[str, str]         # id, text and the commit that introduced it

def clauses() -> tuple[dict[str, Clause], dict[str, Clause]]:
    """The clauses in the commit messages of the trunk: the live ones and the superseded ones, by id."""
    log = git("log", "--reverse", "--format=%H%n%B%n==END==").stdout
    live: dict[str, Clause] = {}
    dead: dict[str, Clause] = {}
    for block in log.split("==END==\n"):
        lines = block.strip().split("\n")
        if not lines or not lines[0]:
            continue
        sha = lines[0][:8]
        for l in lines[1:]:
            if l.startswith("Clause: "):
                cid, _, text = l[8:].partition(": ")
                live[cid] = {"id": cid, "text": text, "commit": sha}
            elif l.startswith("Supersedes: "):
                old = l[12:].strip()
                if old in live:
                    dead[old] = live.pop(old)
    return live, dead

def cmd_clauses(a: Args) -> None:
    """Every live clause with its text, and how many were superseded."""
    live, dead = clauses()
    for c in sorted(live.values(), key=lambda c: c["id"]):
        print("%-7s %s" % (c["id"], c["text"]))
    print("%d live, %d superseded" % (len(live), len(dead)))
