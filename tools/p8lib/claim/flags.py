"""What the board says under a card, and where a file that is asked for falls. Its fault lines are the core's: p8b status."""
from __future__ import annotations

import os

from p8lib.gitio import ROOT
from p8lib.record import Card
from p8lib.jurisdiction import leased, module_of_path, owner_of
from p8lib.settings import raw_config
from p8lib.claim.holding import contracts_held_elsewhere

def limit() -> int:
    """The minutes a card may be in hand or wait for an agent, and a need may wait: flow.card_minutes, ten when the project does not say."""
    found: object = raw_config().get("flow", {}).get("card_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10

def still_waits(c: Card, cards: dict[str, Card]) -> list[str]:
    """The cards a waiting card named that are not done yet."""
    return [w for w in c.get("waits_on", []) if cards.get(w, {}).get("status") != "done"]

def notes(cid: str, c: Card, cards: dict[str, Card], accept: str | None) -> list[str]:
    """What the board says under a card: what closes a card in play, the card an open one is queued behind, and
    the cards a waiting one waits on. None of these is a fault."""
    out = ["Accept: %s" % accept] if accept and c.get("status") == "doing" else []
    ahead = [h.card for h in contracts_held_elsewhere("", c.get("contract") or [], cards)] if c.get("status") == "open" else []
    out += ["queued behind %s" % ", ".join(dict.fromkeys(ahead))] if ahead else []
    if c.get("status") == "waiting" and still_waits(c, cards):
        out.append("waiting on %s: %s" % (", ".join(still_waits(c, cards)), c.get("waits_why")))
    return out

def place(path: str, doing: dict[str, Card]) -> str:
    """Where a file that is asked for falls, in the words of a fault line."""
    cid, holder = owner_of(path, doing) if path else (None, None)
    if cid and path in leased(doing[cid]):
        return "leased by %s on card %s" % (holder, cid)
    if cid:
        return "in the module %s, where card %s (%s) works" % (module_of_path(path), cid, holder)
    above = [path[:i] for i, c in enumerate(path) if c == "/"]  # looked for on disk, since an event is let start Git only so often
    inside = next((d for d in above if os.path.exists(os.path.join(ROOT, d, ".p8", "schematic.json"))), None)
    if inside:
        return "inside the nested project %s, whose own board holds it" % inside
    module = module_of_path(path) if path else None
    return "in the module %s, which nobody holds" % module if module else "in no module"
