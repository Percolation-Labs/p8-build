"""Needs on the record: who asked for which file, who took them, and which of them were answered or closed."""
from __future__ import annotations

import hashlib, json, re
from dataclasses import dataclass, replace
from urllib.parse import quote

from p8lib.gitio import Json, PROJECT, blob_at, git, tip
from p8lib.record import Event, events, folder, kept

Taken = dict[str, dict[str, Json]]   # the needs taken on one path: the key of each need, with who took it, for which card and when, and how it was closed

ANSWERS = re.compile(r"^Answers:\s*([^:(]+?)\s*(?:\(\s*([^)]*?)\s*\))?\s*:\s*(.*)$", re.M)

NAMES = re.compile(r"^n-[0-9a-f]{6}$")   # what in the brackets of an Answers line is the name of a need

@dataclass(frozen=True)
class Need:
    """One need as the record holds it now. Any field but the key may be missing on an old record."""
    key: str
    agent: str
    path: str | None
    why: str
    t: float
    taken_by: str | None = None
    card: str | None = None
    answered_in: str | None = None
    verdict: str | None = None
    closed_by: str | None = None    # who closed it with p8 close-need, by a commit (answered_in) or by a reason
    reason: str | None = None

    @property
    def settled(self) -> bool:
        """Whether nobody waits on this need any more: a commit answered it, or it was closed with a reason."""
        return self.answered_in is not None or self.closed_by is not None

    @property
    def id(self) -> str:
        """The short name of this need: what an Answers line gives to say which need it answers. It is worked out
        from the need itself, so every need on the record has had one from the moment it was asked."""
        return "n-" + hashlib.sha1(self.key.encode()).hexdigest()[:6]

@dataclass(frozen=True)
class Answer:
    """One Answers line of a commit on the trunk: who wrote the commit, on which card, to whom, which need it names
    and what it says. need is None on a line that names no need."""
    commit: str
    author: str
    t: int
    card: str
    agent: str
    text: str
    need: str | None = None

def need_slot(path: str | None) -> str:
    """A named path keeps its old key. The raw @ key cannot collide with a real path, whose @ is escaped."""
    return quote(str(path), safe="") if path else "@unfiled"

def needs_file(path: str | None) -> str:
    """Where the board keeps who took the needs on one path. Two takers change the same file, so only one wins."""
    return "%s/needs/%s.json" % (PROJECT, need_slot(path))

def taken_on(path: str | None, at: str | None = None) -> tuple[str | None, Taken]:
    """The needs taken on one path, with the blob they were read from."""
    sha = blob_at(at or tip(), needs_file(path))
    if not sha:
        return None, {}
    held: Taken = json.loads(git("cat-file", "-p", sha).stdout).get("taken", {})
    return sha, held

def answers_in(commits: str) -> list[Json]:
    """The Answers lines of the commits in a range of the trunk, oldest first, each as the fields of an Answer."""
    log = git("log", "--reverse", "--format=%x01%h%x02%an%x02%at%x02%(trailers:key=Card,valueonly,separator=%x2C)%x02%B", commits, check=False).stdout
    out: list[Json] = []
    for entry in log.split("\x01")[1:]:
        sha, author, when, card, body = entry.split("\x02", 4)
        out += [[sha, author, int(when), card.strip(), m.group(1), m.group(3).strip(),
                 m.group(2) if m.group(2) and NAMES.match(m.group(2)) else None] for m in ANSWERS.finditer(body)]
    return out

def answers() -> list[Answer]:
    """Every Answers line of every commit on the trunk, oldest first."""
    head = tip("HEAD")
    return [Answer(*row) for row in kept("answers", head, True, answers_in)] if head else []

def after(n: Need, a: Answer) -> bool:
    """Whether a line could answer a need at all: the need was taken, and the line was written after it was asked."""
    return bool(n.taken_by) and a.t >= int(n.t)

def reaches(n: Need, a: Answer) -> bool:
    """Whether a line that names no need is in a position to answer one: written after the need was taken, on the card
    the need is attached to, to the agent that asked. Only the holder of a card commits on it, so the card stands for
    the taker and for the agent the coordinator put on it. A need on no card takes its taker's own commit. A line that
    names a need needs none of this: the name says which need it answers, wherever the line is written."""
    return after(n, a) and a.agent == n.agent and (a.card == n.card if n.card else a.author == n.taken_by)

def answered(found: list[Need], given: list[Answer]) -> dict[str, Answer]:
    """Which line answers which need. A line that names a need answers that need and nothing else, so a refusal
    cannot be read off another need's line. A line that names none answers one need, the oldest it reaches that no
    other line has: one line closes one need, and a need no line reached stays open instead of closing quietly."""
    mine = {n.id: n for n in found}
    out: dict[str, Answer] = {}
    spare: list[Answer] = []
    for a in given:
        if a.need is None:
            spare.append(a)
        elif a.need in mine and a.need not in out and after(mine[a.need], a):
            out[a.need] = a
    for a in spare:
        hit = next((n for n in sorted(found, key=lambda n: n.t) if n.id not in out and reaches(n, a)), None)
        if hit:
            out[hit.id] = a
    return out

def read(e: Event, taken: Taken) -> Need:
    """One need event as a need, with the take that matches it and how it was closed. An event may lack any field."""
    agent, t = str(e.get("agent") or "?"), float(e.get("t") or 0)
    take: dict[str, Json] = taken.get("%s|%s" % (t, agent), {})
    shut: dict[str, Json] = take.get("closed") or {}
    return Need("%s|%s" % (t, agent), agent, str(e["path"]) if e.get("path") else None, str(e.get("why") or e.get("text") or ""), t,
                take.get("by"), take.get("card"), shut.get("commit"), "closed" if shut else None, shut.get("by"), shut.get("why"))

def verdict(text: str) -> str:
    """What a line says became of a need. A line that says neither reads as unsaid: the record never reports a
    verdict nobody wrote, and a trailer that answers no need of its card reaches no need at all."""
    return "refused" if "refused" in text else "taken in" if "taken in" in text else "unsaid"

def closed(n: Need, a: Answer | None) -> Need:
    """One need with the line that answered it, if a line did."""
    return n if a is None else replace(n, answered_in=a.commit, verdict=verdict(a.text))

def needs(at: str | None = None, changed: dict[str, str] | None = None, added: Event | None = None) -> list[Need]:
    """Every need on the record, oldest first, with who took it and the commit that answered it, as the board stands
    now or stood at a commit, with the files and the event of a commit not made yet read on top. A need with no path
    and one written before needs could be taken read the same as any other."""
    takes: dict[str, Taken] = {name: kept.get("taken", {}) for name, kept in folder(at or tip(), "%s/needs" % PROJECT, changed).items()}
    found = [read(e, takes.get(need_slot(e.get("path")), {}))
             for e in events(at, added) if e.get("kind") == "need"]
    given = answered([n for n in found if not n.settled], answers())
    return [closed(n, given.get(n.id)) for n in found]

def tally(found: list[Need]) -> dict[str, tuple[int, int]]:
    """For each card, how many needs are attached to it and how many of those are answered or closed."""
    out: dict[str, tuple[int, int]] = {}
    for n in found:
        if n.card:
            had = out.get(n.card, (0, 0))
            out[n.card] = (had[0] + 1, had[1] + n.settled)
    return out
