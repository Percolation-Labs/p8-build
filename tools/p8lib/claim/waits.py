"""What waits on somebody and who is at work, asked of the core: the needs, as p8b needs gives them, and the one state
of every agent, as p8b status gives it. Where this tool has no p8b to ask, the release installed on
this machine answers for it."""
from __future__ import annotations

import json, sys
from dataclasses import dataclass, fields

from p8lib.gitio import Json, now
from p8lib.check import core_says, installed_answers, passed_on  # here too for whoever asks
from p8lib.claim.asking import worked

@dataclass(frozen=True)
class Need:
    """One need as the core judges it on the record now: who asked, who took it, what answered it and whether anybody still waits."""
    id: str
    key: str                    # its name in the board's file of takes
    agent: str
    path: str | None
    why: str
    t: float
    taken_by: str | None
    card: str | None            # the card it was taken onto
    state: str                  # where it stands, in words
    settled: bool               # a commit answered it, or it was closed
    waited_on: bool             # not settled, and who asked neither got the file since nor finished
    unclaimed: bool             # waited on, and nobody took it

def need(said: Json) -> Need:
    """What the core said, by the names this tool knows. A newer p8b may say more, and that is passed over."""
    return Need(**{f.name: said[f.name] for f in fields(Need) if f.name in said})

def asked(words: list[str]) -> Json:
    """What the p8b here, or else the installed one, answers in JSON to a question about the board. None when none can."""
    r = core_says(words, or_installed=True)
    if r is None or r.returncode:
        sys.stderr.write(r.stderr if r else "")
        return None
    return json.loads(r.stdout)

def needs() -> list[Need] | None:
    """Every need on the record, oldest first, as p8b needs gives them by file. None where no p8b here can say."""
    said = asked(["needs", "--all", "--json"])
    return None if said is None else sorted((need(n) for g in said for n in g["needs"]), key=lambda n: n.t)

def agents() -> list[dict[str, Json]]:
    """Each card in hand with its holder, then each agent that just closed one, as p8b status says."""
    said = asked(["status", "--json", "--worked", worked(now())])
    return said["agents"] if said else []

def needs_now() -> list[Need]:
    """Every need on the record, oldest first, for the command that runs."""
    found = needs()
    return found if found is not None else installed_answers(sys.argv[1:])

def tally(found: list[Need]) -> dict[str, tuple[int, int]]:
    """For each card, how many needs are attached to it and how many of those are answered or closed."""
    out: dict[str, tuple[int, int]] = {}
    for n in found:
        if n.card:
            had = out.get(n.card, (0, 0))
            out[n.card] = (had[0] + 1, had[1] + n.settled)
    return out
