"""Where recorded work landed. The record names a commit by the hash it had when it was made. A pull request that lands
by rebase, and a follow that replays what waits, make the same commit again under a new hash."""
from __future__ import annotations

import re
from collections import Counter
from dataclasses import dataclass
from typing import Callable, Hashable

from p8lib.gitio import git
from p8lib.record import Event

FORMAT = "--format=%x1e%H%x1f%h%x1f%at%x1f%s%x1f%B%x1f"

@dataclass(frozen=True)
class Work:
    """One commit: when it was authored, which a rebase keeps, whose work on which card its trailers say it is, and
    what it does to each file, as the blobs before and after and the path."""
    sha: str
    short: str
    at: int
    subject: str
    who: tuple[str, str]
    changes: tuple[str, ...]

    def paths(self) -> tuple[str, ...]:
        return tuple(c.split("\t", 1)[1] for c in self.changes)

def trailer(message: str, key: str) -> str:
    """The last line of a message that gives this key, where p8 commit writes it, or nothing."""
    return next(iter(re.findall(r"^%s: (.+)$" % key, message, re.M)[::-1]), "")

def works(*which: str, inp: str | None = None) -> list[Work]:
    """The commits one start of git log names."""
    out: list[Work] = []
    for row in git("log", FORMAT, *which, inp=inp).stdout.split("\x1e")[1:]:
        sha, short, at, subject, message, changes = row.split("\x1f")
        who = (trailer(message, "Card"), trailer(message, "Agent"))
        out.append(Work(sha, short, int(at), subject, who, tuple(c for c in changes.split("\n") if c)))
    return out

def named(commits: list[Work], recorded: list[str]) -> dict[str, Work]:
    """Each recorded hash, which is a short one, with the commit among these that has it."""
    short = {w.sha[:n]: w for n in {len(r) for r in recorded} for w in commits}
    return {r: short[r] for r in recorded if r in short}

def alike(old: dict[str, Work], free: dict[str, Work], key: Callable[[Work], Hashable]) -> dict[str, Work]:
    """Each old commit with the one free commit that has its key. A key that two of either share settles nothing."""
    asking = Counter(key(o) for o in old.values())
    having: dict[Hashable, list[Work]] = {}
    for w in free.values():
        having.setdefault(key(w), []).append(w)
    return {r: having[key(o)][0] for r, o in old.items() if asking[key(o)] == 1 and len(having.get(key(o), [])) == 1}

def by_time(asked: list[Event], found: dict[str, Work], old: dict[str, Work], free: dict[str, Work]) -> None:
    """Find what is left by its time: for work whose own commit this machine does not have, or whose files others changed too: the one free commit
    of that agent on that card, with that many files, authored after the last commit recorded there and before this
    one was. An agent commits and records one at a time, so no other work of theirs falls in between."""
    since: dict[tuple[str, str], int] = {}
    for e in asked:
        who, r = (e["card"], e["agent"]), e["commit"]
        fits = [w for w in free.values() if w.who == who and since.get(who, 0) <= w.at <= e["t"] and len(w.changes) == e["files"]
                and (r not in old or old[r].subject == w.subject)]
        since[who] = int(e["t"])
        if len(fits) == 1 and r not in found:
            found[r] = free.pop(fits[0].sha)

def with_changes(commits: list[str]) -> list[Work]:
    """These commits with what each does to its files, in one start of Git. One this machine does not have is left out."""
    return works("--raw", "--no-abbrev", "--no-renames", "--no-walk", "--ignore-missing", "--stdin", inp="\n".join(commits) + "\n")

def moved(asked: list[Event], found: dict[str, Work], main: list[Work]) -> None:
    """Find the commits main has under a new hash: the one with the same trailers and subject that makes the same
    change, or else that touches the same files, then the one its time allows."""
    waiting = [e["commit"] for e in asked if e["commit"] not in found]
    cards = {e["card"] for e in asked if e["commit"] not in found}
    spare = {w.sha for w in main if w.who[0] in cards} - {w.sha for w in found.values()}
    read = with_changes(waiting + sorted(spare))
    free, old = {w.sha: w for w in read if w.sha in spare}, named(read, waiting)
    keys: list[Callable[[Work], Hashable]] = [lambda w: (w.who, w.subject, w.changes), lambda w: (w.who, w.subject, w.paths())]
    for key in keys:
        for r, w in alike({r: o for r, o in old.items() if r not in found}, free, key).items():
            found[r] = free.pop(w.sha)
    by_time(asked, found, old, free)

def where_landed(ev: list[Event]) -> dict[str, Work]:
    """The commit of main that holds the work of each recorded commit, by the recorded hash: that very commit if main
    has it, or the one it became. Work with no such commit, or with two it could be, is left out and never guessed.
    All of it is two starts of Git, whatever the number of commits."""
    asked = sorted((e for e in ev if e["kind"] == "commit"), key=lambda e: e["t"])
    main = works("HEAD")
    found = named(main, [e["commit"] for e in asked])
    if len(found) < len({e["commit"] for e in asked}):
        moved(asked, found, main)
    of_main = {w.sha: w for w in main}  # its short hash is the one Git gives where nobody asks for whole hashes
    return {r: of_main[w.sha] for r, w in found.items()}
