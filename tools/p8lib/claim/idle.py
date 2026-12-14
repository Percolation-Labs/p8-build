"""The one rule for which open cards wait for an agent, and since when. p8 status, the fault lines and the state file
read it here. p8b watch knows the same rule in core/src/watch/watch_idle.ml, and one story holds the two together."""
from __future__ import annotations

from dataclasses import dataclass, field

from p8lib.gitio import schematic
from p8lib.record import Card, Event
from p8lib.settings import raw_config
from p8lib.claim.founding import founding, founding_ahead
from p8lib.claim.holding import contracts_held_elsewhere

BECAME: dict[str, str] = {"open": "open", "handed_back": "open", "claim": "doing", "waiting": "waiting", "parked": "parked",
                          "done": "done"}  # the status an event leaves its card in. Any other event moves no card, but a take that opened one

@dataclass
class Moves:
    """When the cards of a board moved, as its events say: when each took the status it has last, when each last left
    an agent's hands, and when the record began."""
    began: float = 0.0
    status: dict[str, tuple[str, float]] = field(default_factory=dict)
    left: dict[str, float] = field(default_factory=dict)

def limit() -> int:
    """The minutes a card may be in hand or wait for an agent, and a need may wait: flow.card_minutes, ten when the project does not say."""
    found: object = raw_config().get("flow", {}).get("card_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10

def became(e: Event) -> str | None:
    """The status an event leaves its card in, or none when it moves no card."""
    if not e.get("card"):
        return None
    return "open" if e.get("kind") == "take" and e.get("opened") else BECAME.get(str(e.get("kind")))

def moves(ev: list[Event]) -> Moves:
    """The events of a board, oldest first, read for when its cards moved."""
    out = Moves(began=float(ev[0].get("t") or 0) if ev else 0.0)
    for e, now in ((e, became(e)) for e in ev):
        if now is None:
            continue
        cid, t = str(e["card"]), float(e.get("t") or 0)
        was = out.status.get(cid, (None, t))[0]
        if was in ("doing", None) and e["kind"] not in ("open", "take", "claim"):
            out.left[cid] = t
        if was != now:
            out.status[cid] = (now, t)
    return out

def queued_behind(c: Card, cards: dict[str, Card]) -> list[str]:
    """The cards in play that hold a contract an open card was cut with. It cannot be claimed before they close."""
    return [h.card for h in contracts_held_elsewhere("", c.get("contract") or [], cards)] if c.get("status") == "open" else []

def free_since(cards: dict[str, Card], ev: list[Event]) -> dict[str, float]:
    """The open cards an agent could take now, each with the moment from which it could: the later of when it became
    open and when the last card before it got out of its way. Before a card stands each card in play that holds a
    contract it was cut with, and before a founding card each earlier one that is neither done nor parked. A card
    whose opening is not on the record counts from the start of the record."""
    s, m = schematic(), moves(ev)
    order, later = founding(s), founding_ahead(cards, s)
    def free(cid: str, c: Card) -> float:
        wanted = set(c.get("contract") or [])
        gone = [m.left[k] for k, h in cards.items() if k != cid and k in m.left and wanted & set(h.get("contract") or [])]
        earlier = order[:order.index(cid)] if cid in order else []
        turns = [m.status[k][1] for k in earlier if m.status.get(k, ("", 0.0))[0] in ("done", "parked")]
        return max([m.status[cid][1] if cid in m.status else m.began] + gone + turns)
    return {cid: free(cid, c) for cid, c in sorted(cards.items())
            if c.get("status") == "open" and cid not in later and not queued_behind(c, cards)}

def unstaffed(cards: dict[str, Card], ev: list[Event], now: float) -> list[str]:
    """The open cards that wait for an agent: free to take for longer than flow.card_minutes, and taken by nobody."""
    return [cid for cid, since in free_since(cards, ev).items() if (now - since) / 60 > limit()]

