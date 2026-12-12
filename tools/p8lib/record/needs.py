"""Needs on the record: who asked for which file, who took them, and which of them a commit has answered."""
from __future__ import annotations

import json, re
from dataclasses import dataclass
from urllib.parse import quote

from p8lib.gitio import Json, PROJECT, blob_at, git, tip
from p8lib.record import Event, events, folder, kept

Taken = dict[str, dict[str, Json]]   # the needs taken on one path: the key of each need, with who took it, for which card and when

ANSWERS = re.compile(r"^Answers:\s*([^:]+?)\s*:\s*(.*)$", re.M)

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

@dataclass(frozen=True)
class Answer:
    """One Answers line of a commit on the trunk: who wrote the commit, on which card, to whom and what it says."""
    commit: str
    author: str
    t: int
    card: str
    agent: str
    text: str

def needs_file(path: str) -> str:
    """Where the board keeps who took the needs on one path. Two takers change the same file, so only one wins."""
    return "%s/needs/%s.json" % (PROJECT, quote(path, safe=""))

def taken_on(path: str, at: str | None = None) -> tuple[str | None, Taken]:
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
        out += [[sha, author, int(when), card.strip(), m.group(1), m.group(2).strip()] for m in ANSWERS.finditer(body)]
    return out

def answers() -> list[Answer]:
    """Every Answers line of every commit on the trunk, oldest first."""
    head = tip("HEAD")
    return [Answer(*row) for row in kept("answers", head, True, answers_in)] if head else []

def answer_for(agent: str, t: float, take: dict[str, Json], given: list[Answer]) -> Answer | None:
    """The commit that closes a taken need: made after the need was recorded, with an Answers line that names the agent
    who asked, on the card the need is attached to. Only the holder of a card commits on it, so the card stands for
    the taker and for the agent the coordinator put on it. A need on no card is closed by the taker's own commit."""
    on: Json = take.get("card")
    return next((a for a in given if a.agent == agent and a.t >= int(t) and (a.card == on if on else a.author == take.get("by"))), None)

def read(e: Event, taken: Taken, given: list[Answer]) -> Need:
    """One need event as a need, with the take and the answer that match it. An event may lack any field."""
    agent, t = str(e.get("agent") or "?"), float(e.get("t") or 0)
    key = "%s|%s" % (t, agent)
    take: dict[str, Json] = taken.get(key, {})
    a = answer_for(agent, t, take, given) if take else None
    verdict = ("refused" if "refused" in a.text else "taken in") if a else None
    return Need(key, agent, e.get("path"), str(e.get("why") or e.get("text") or ""), t, take.get("by"), take.get("card"), a.commit if a else None, verdict)

def needs(at: str | None = None) -> list[Need]:
    """Every need on the record, oldest first, with who took it and the commit that answered it, as the board stands
    now or stood at a commit. A need with no path and one written before needs could be taken read the same as any other."""
    given = answers()
    takes: dict[str, Taken] = {name: kept.get("taken", {}) for name, kept in folder(at or tip(), "%s/needs" % PROJECT).items()}
    return [read(e, takes.get(quote(str(e["path"]), safe=""), {}) if e.get("path") else {}, given)
            for e in events(at) if e.get("kind") == "need"]

def tally(found: list[Need]) -> dict[str, tuple[int, int]]:
    """For each card, how many needs are attached to it and how many of those are answered."""
    out: dict[str, tuple[int, int]] = {}
    for n in found:
        if n.card:
            had = out.get(n.card, (0, 0))
            out[n.card] = (had[0] + 1, had[1] + (n.answered_in is not None))
    return out
