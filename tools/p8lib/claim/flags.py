"""What the board raises by itself: every fault line, so a flag never waits on someone's memory."""
from __future__ import annotations

from p8lib.record import Card
from p8lib.record.needs import Need
from p8lib.settings import raw_config
from p8lib.jurisdiction import module_of_path, nested_in, owner_of, taken_at
from p8lib.claim.holding import fault_lines
from p8lib.delivery.finished import in_place_lines

def limit() -> int:
    """The minutes a card may be in hand and a need may wait: flow.card_minutes, ten when the project does not say."""
    found: object = raw_config().get("flow", {}).get("card_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10

def late_cards(cards: dict[str, Card], now: float) -> list[str]:
    """One line for each card in someone's hands longer than the limit, with the holder and the minutes."""
    out: list[str] = []
    for cid, c in sorted(cards.items()):
        since = taken_at().get((cid, "")) if c.get("status") == "doing" else None
        if since is not None and (now - float(since)) / 60 > limit():
            out.append("fault line: the card %s has been in the hands of %s for %d minutes, past the %d of flow.card_minutes. Cut it "
                       "smaller, or record what blocks it with p8 need." % (cid, c.get("owner"), (now - float(since)) / 60, limit()))
    return out

def idle_cards(cards: dict[str, Card]) -> list[str]:
    """One line for each open card that no agent has."""
    return ["fault line: the card %s is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park." % cid
            for cid, c in sorted(cards.items()) if c.get("status") == "open"]

def unclaimed(found: list[Need], now: float) -> dict[str, list[Need]]:
    """The needs nobody took within the limit, under the file each asks for. A need that names no file is under ""."""
    waiting: dict[str, list[Need]] = {}
    for n in found:
        if not n.taken_by and (now - n.t) / 60 > limit():
            waiting.setdefault(n.path or "", []).append(n)
    return waiting

def late_needs(cards: dict[str, Card], found: list[Need], now: float) -> list[str]:
    """One line for each file whose needs nobody took within the limit, with who holds the file and the minutes."""
    waiting = unclaimed(found, now)
    doing = {k: c for k, c in cards.items() if c.get("status") == "doing"}
    return ["fault line: %s on %s, %s, unclaimed for %d minutes, past the %d of flow.card_minutes. Asked by %s.%s" % (
        "1 need" if len(ns) == 1 else "%d needs" % len(ns), path or "no named file", place(path, doing),
        (now - min(n.t for n in ns)) / 60, limit(), ", ".join(sorted({n.agent for n in ns})),
        " Take it: p8 take %s --agent <you>" % path if path else "") for path, ns in sorted(waiting.items())]

def place(path: str, doing: dict[str, Card]) -> str:
    """Where a file that is asked for falls, in the words of a fault line."""
    cid, holder = owner_of(path, doing) if path else (None, None)
    if cid:
        return "held by %s on card %s" % (holder, cid)
    if path and nested_in(path):
        return "inside the nested project %s, whose own board holds it" % nested_in(path)
    module = module_of_path(path) if path else None
    return "in the module %s, which nobody holds" % module if module else "in no module"

def flags(cards: dict[str, Card], found: list[Need], now: float) -> list[str]:
    """Every fault line of the board: a module with two holders, a file edited in place, a card in hand too long, an open card nobody has,
    and a need nobody took. The time is given, so the same board can be read as it will stand later."""
    return fault_lines(cards) + in_place_lines(cards) + late_cards(cards, now) + idle_cards(cards) + late_needs(cards, found, now)
