"""Finished work that origin's trunk does not hold. A card closes on a commit of the clone it was made in, so a clone that
stops before it delivers leaves a card that reads as done and work nobody else has.

It is worked out when p8 status or p8 board is asked, and never kept in the state file: what it says of this clone is
true of this clone only. A card is matched by its Card line and not by a hash, since a delivery by rebase and a follow
make a commit again under another one. p8b watch tells the coordinator of the same cards, by the same rule in watch_undelivered.ml."""
from __future__ import annotations

import os, re

from p8lib.gitio import P8DIR, git, tip
from p8lib.record import Card, Event
from p8lib.claim.flags import limit
from p8lib.delivery.stale import TRUNK

CARD = re.compile(r"^Card: (.+?)\s*$", re.M)  # anywhere in a message: a squash by the host leaves it above the last paragraph

PATIENCE = 6                      # how many times flow.card_minutes a done card may wait: finished cards are delivered in batches

SHALLOW = os.path.join(os.path.dirname(P8DIR), "shallow")  # there while this clone holds only the newest part of the history

def carried(commits: str) -> set[str]:
    """Every card that a commit of the project's folder among these carries, from one read of the history."""
    return set(CARD.findall(git("log", "--full-history", "--format=%B", commits, "--", ".").stdout))

def closed_on(ev: list[Event], cards: dict[str, Card]) -> dict[str, list[Event]]:
    """The commits the record holds of each card that is done, oldest first, without any that was taken back. A card
    marked no_commit owes none."""
    back = [str(e["commit"]) for e in ev if e.get("kind") == "taken_back" and e.get("commit")]
    out: dict[str, list[Event]] = {}
    for e in ev:
        c, sha = cards.get(str(e.get("card")), {}), str(e.get("commit"))
        if (e.get("kind") == "commit" and c.get("status") == "done" and not c.get("no_commit")
                and not any(sha.startswith(b) or b.startswith(sha) for b in back)):  # a short hash grows with the history
            out.setdefault(str(e["card"]), []).append(e)
    return out

def overdue(ev: list[Event], cards: dict[str, Card], now: float) -> dict[str, tuple[int, list[Event]]]:
    """Each done card with commits that closed longer ago than a delivery may take: the minutes since, and its commits."""
    closed = {str(e["card"]): float(e["t"]) for e in ev if e.get("kind") == "done" and e.get("card") and e.get("t")}
    waits = {cid: (int((now - closed.get(cid, float(mine[-1]["t"]))) / 60), mine) for cid, mine in closed_on(ev, cards).items()}
    return {cid: w for cid, w in sorted(waits.items()) if w[0] >= PATIENCE * limit()}

def way_out(mine: list[Event], here: bool) -> str:
    """What delivers the commits of one card, by where they are: on this clone's trunk, in no object of this clone, or
    in this clone beside its trunk."""
    if here:
        return "This clone's trunk holds it: deliver it with p8 pr."
    gone = [e for e in mine if tip("%s^{commit}" % e["commit"]) is None]
    if gone:
        return ("This clone does not hold %s, so it is only in the clone of %s, which must not be reset: deliver it from there with p8 pr. "
                "If it was delivered since, p8 follow brings it here." % (
                    ", ".join(str(e["commit"]) for e in gone), " and that of ".join(sorted({str(e["agent"]) for e in gone}))))
    return ("This clone holds it, but not on its trunk, so a branch may be waiting to land: git branch -a --contains %s. "
            "Land that branch, or bring the commit to the trunk and deliver it with p8 pr." % mine[-1]["commit"])

def undelivered_lines(cards: dict[str, Card], ev: list[Event], now: float) -> list[str]:
    """One fault line for each card done longer ago than a delivery may take, whose Card line no commit on origin's trunk
    carries, as this clone last saw that trunk. None where there is no such trunk to ask, or where this clone holds only
    a part of its history. It is one start of Git, and one more only when a card is named."""
    late = overdue(ev, cards, now)
    trunk = tip(TRUNK) if late and not os.path.exists(SHALLOW) else None
    if not trunk:
        return []
    landed = carried(TRUNK)
    lost = {cid: w for cid, w in late.items() if cid not in landed}
    here = carried(TRUNK + "..HEAD") if lost else set()
    return ["fault line: the card %s is done, and no commit on origin's trunk, last seen here at %s, carries it: %s. It has waited %d minutes "
            "for delivery, past the %d that are %d times flow.card_minutes. %s" % (
                cid, trunk[:8], ", ".join("%s by %s" % (e["commit"], e["agent"]) for e in mine), minutes, PATIENCE * limit(), PATIENCE,
                way_out(mine, cid in here)) for cid, (minutes, mine) in lost.items()]
