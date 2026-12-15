"""One holder for each file and each contract: what a claim, an extension, a commit and a closing card owe to that rule."""
from __future__ import annotations

import json

from p8lib.gitio import Args, Json, git
from p8lib.record import Card, card_path, record
from p8lib.settings import raw_config
from p8lib.jurisdiction import Hold
from p8lib.claim.signs import declared_step, silent_minutes
from p8lib.claim.recording import landed

def contracts_held_elsewhere(cid: str, contracts: list[str], cards: dict[str, Card]) -> list[Hold]:
    """The modules among these whose contract a card in play other than this one was cut with, each with who holds
    it. Sharing a module is no wait: files are leased one by one, and only a contract has one holder."""
    return [Hold(m, k, c.get("owner"), 0.0) for m in contracts for k, c in sorted(cards.items())
            if k != cid and c.get("status") == "doing" and m in (c.get("contract") or [])]

def lease_term() -> int:
    """The minutes an agent may be quiet before it counts as stopped and the leases its card holds free:
    flow.quiet_minutes."""
    found: object = raw_config().get("flow", {}).get("quiet_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10

STEP_CAP = 100  # the longest a declared step holds a lease, in minutes from when it was declared: it outlasts many quiet periods

def stepping(h: Hold, now: float) -> bool:
    """Whether the holder is inside a step it declared on that card, which holds the lease up to STEP_CAP."""
    step = declared_step(h.holder, h.card)
    return step is not None and now < step[0] + 60 * min(step[1], STEP_CAP)

def expired(h: Hold, now: float) -> bool:
    """Whether a lease may be taken: its holder has been silent on that card past flow.quiet_minutes, and the last
    step it declared there has passed. A card being worked on, by any command on it or a flash, is never expired
    however long it has been in hand."""
    quiet = silent_minutes(h.holder, h.card, now)
    return quiet is not None and quiet > lease_term() and not stepping(h, now)

def take(a: Args, card: Card, sha: str | None, kind: str, modules: list[str], **fields: Json) -> bool:
    """Write a card that now works in these modules. It loses if the card is no longer what was read. A module is
    where a card may work and holds nobody out: only files and contracts are held, and only the core decides them."""
    new = git("hash-object", "-w", "--stdin", inp=json.dumps(card, sort_keys=True, indent=1) + "\n").stdout.strip()
    path = card_path(a.card)
    return record(kind, _files={path: new}, _unchanged={path: sha}, card=a.card, agent=a.agent, **fields)

def owes_commit(cid: str, card: Card) -> bool:
    """Whether a card may not close yet: no commit carries its Card line, and the design did not mark it no_commit."""
    return not card.get("no_commit") and cid not in landed()
