"""Clauses: read from the commit messages of the trunk, oldest first, and which ids are spent. The core says which of them a test names."""
from __future__ import annotations

from p8lib.gitio import git

Clause = dict[str, str]         # id, text, the commit that introduced it and the card that commit names, or ""

def lines_of(message: str) -> tuple[list[tuple[str, str]], list[str]]:
    """What a commit message says of clauses: each one it introduces, its id and its text, and each id it retires."""
    lines = message.split("\n")
    said = [l[8:].partition(": ") for l in lines if l.startswith("Clause: ")]
    return [(cid.strip(), text) for cid, _, text in said], [l[12:].strip() for l in lines if l.startswith("Supersedes: ")]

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

def in_order(message: str) -> str:
    """The message with each Supersedes line whose id it also introduces put just above that clause. The history is
    read line by line, so one left below would retire the new text along with the old."""
    both = {cid for cid, _ in lines_of(message)[0]} & set(lines_of(message)[1])
    out: list[str] = []
    for l in message.split("\n"):
        cid = l[8:].partition(": ")[0].strip() if l.startswith("Clause: ") else ""
        if cid in both:
            out.append("Supersedes: " + cid)
        if not (l.startswith("Supersedes: ") and l[12:].strip() in both):
            out.append(l)
    return "\n".join(out)

def next_free(cid: str, taken: set[str]) -> str:
    """The id after the highest one taken with the same prefix, so a number that was skipped or retired stays unused."""
    prefix = prefix_of(cid)
    return "%s-%d" % (prefix, 1 + max([int(n) for p, _, n in (t.rpartition("-") for t in taken) if p == prefix and n.isdecimal()], default=0))

def reused(message: str, trunk: str) -> list[str]:
    """Why a commit with this message may not be made: one line for each clause whose id the message gives twice, or
    that a commit of this trunk or of origin's, as last fetched, already introduced and the message does not supersede.
    A retired id is spent too, and so is one whose commit was reverted, because tests and records still name it. One
    read of the history answers for every clause, and a message with no clause reads nothing."""
    new, retired = lines_of(message)
    if not new:
        return []
    live, dead = clauses("--ignore-missing", trunk, "HEAD")  # a project may have no commit yet, or no origin
    before, ids = {**dead, **live}, [cid for cid, _ in new]
    taken, out = {*before, *ids}, []
    for n, cid in enumerate(ids):
        twice = cid in ids[:n]
        if not twice and (cid not in before or cid in retired):
            continue
        free = next_free(cid, taken)
        taken.add(free)
        if twice:
            out.append("%s: this message introduces it twice. The next free id is %s." % (cid, free))
        else:
            out.append("%s: the commit %s already introduced it: %s\n    The next free id is %s. If this text replaces that one, add the line: Supersedes: %s" % (
                cid, before[cid]["commit"], before[cid]["text"], free, cid))
    return out

def prefix_of(cid: str) -> str:
    """The part of a clause id before its number: STK of STK-2."""
    return cid.rpartition("-")[0]
