"""Clauses: read from the commit messages of the trunk, oldest first, and which ids are spent. The core says which of them a test names."""
from __future__ import annotations

from p8lib.gitio import git

Clause = dict[str, str]         # id, text, the commit that introduced it and the card that commit names, or ""

def clauses(*tips: str) -> tuple[dict[str, Clause], dict[str, Clause]]:
    """The clauses in the commit messages of the trunk, or of the tips given: the live ones and the superseded ones, by id."""
    log = git("log", "--reverse", "--format=%H%n%B%n==END==", *tips).stdout
    live: dict[str, Clause] = {}
    dead: dict[str, Clause] = {}
    for block in log.split("==END==\n"):
        lines = block.strip().split("\n")
        if not lines or not lines[0]:
            continue
        sha = lines[0][:8]
        card = next((l[6:].strip() for l in lines if l.startswith("Card: ")), "")
        for l in lines[1:]:
            if l.startswith("Clause: "):
                cid, _, text = l[8:].partition(": ")
                live[cid] = {"id": cid, "text": text, "commit": sha, "card": card}
            elif l.startswith("Supersedes: "):
                old = l[12:].strip()
                if old in live:
                    dead[old] = live.pop(old)
    return live, dead
