"""What the record holds of a card's work on the trunk. A commit is recorded on the board before it moves the trunk, so
a trunk commit the record never heard of was made outside p8 commit, or by a commit stopped before that order held.
A card closes only on work the record holds a verification of."""
from __future__ import annotations

import sys
from dataclasses import dataclass

from p8lib.gitio import git
from p8lib.record import Card, Event, events

@dataclass(frozen=True)
class Landed:
    """One commit on the trunk that carries a card's Card line: its short hash and the second it was committed. A
    commit replayed onto the trunk by a follow has a new hash and keeps its time, so the record is matched by time."""
    commit: str
    t: int

def landed() -> dict[str, list[Landed]]:
    """Every card's commits on the trunk, oldest first, from one read of the history of the project's folder."""
    out: dict[str, list[Landed]] = {}
    said = git("log", "--reverse", "--format=%h %ct %(trailers:key=Card,valueonly,separator=%x2C)", "HEAD", "--", ".", check=False).stdout
    for line in said.splitlines():
        commit, t, card = (line.split(" ", 2) + [""])[:3]
        if card.strip():
            out.setdefault(card.strip(), []).append(Landed(commit, int(t)))
    return out

def times(said: list[Event], kind: str, cid: str) -> list[float]:
    """When the record heard each event of one kind on one card, oldest first."""
    return sorted(float(e["t"]) for e in said if e["kind"] == kind and e.get("card") == cid)

def unheard(cid: str, mine: list[Landed], said: list[Event]) -> list[Landed]:
    """The trunk commits of a card the record holds no event of. Each commit event answers the newest commit of the card
    made at or before it that no other event answered, and a verification of the card answers every commit made at or
    before it, because the clean copy it ran on held them all."""
    open_ = list(mine)
    for t in times(said, "commit", cid):
        made = [c for c in open_ if c.t <= t]
        if made:
            open_.remove(made[-1])
    checked = times(said, "verified", cid)
    return [c for c in open_ if not any(t >= c.t for t in checked)]

def unheard_lines(cards: dict[str, Card]) -> list[str]:
    """One fault line for each trunk commit of a card not done that the record holds no event of. A done card closed
    on a verification, so only one still open can hold such a commit."""
    found, said = landed(), events()
    out: list[str] = []
    for cid, c in sorted((k, c) for k, c in cards.items() if c.get("status") != "done"):
        then = ("Its holder verifies it so the record holds it: p8 verify --agent %s" % c.get("owner") if c.get("status") == "doing"
                else "Claim the card and verify it so the record holds it: p8 verify --agent <you>")
        out += ["fault line: the trunk commit %s carries Card: %s and the record holds no event of it, so it was made outside p8 "
                "commit or by one stopped before it was recorded. %s" % (l.commit, cid, then) for l in unheard(cid, found.get(cid, []), said)]
    return out

def refuse_unverified(cid: str, agent: str) -> None:
    """Refuse to close a card whose last commit on the trunk has no verification of the card recorded at or after it,
    so a card never closes on work nobody verified."""
    mine = landed().get(cid, [])
    if mine and not any(t >= mine[-1].t for t in times(events(), "verified", cid)):
        sys.exit("p8: the record holds no verification of %s, the last commit of the card %s on the trunk, so the card would close "
                 "on work nobody verified. Verify it: p8 verify --agent %s, then p8 done again. The card stays open." % (mine[-1].commit, cid, agent))
