"""What the board raises by itself: every fault line, so a flag never waits on someone's memory."""
from __future__ import annotations

from p8lib.gitio import schematic
from p8lib.record import Card
from p8lib.record.needs import Need
from p8lib.settings import raw_config
from p8lib.jurisdiction import leased, module_of_path, nested_in, owner_of, taken_at
from p8lib.claim.founding import founding_ahead
from p8lib.claim.holding import contracts_held_elsewhere, fault_lines
from p8lib.claim.recording import unheard_lines
from p8lib.delivery.budget import slow_trunk
from p8lib.delivery.finished import in_place_lines
from p8lib.delivery.ground import Ground, ground

def limit() -> int:
    """The minutes a card may be in hand and a need may wait: flow.card_minutes, ten when the project does not say."""
    found: object = raw_config().get("flow", {}).get("card_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10

def late_cards(cards: dict[str, Card], now: float) -> list[str]:
    """One line for each card in someone's hands longer than the limit, with the holder and the minutes."""
    out: list[str] = []
    for cid, c in sorted(cards.items()):
        since = max(taken_at().get((cid, ""), 0.0), c.get("resumed", 0.0)) or None if c.get("status") == "doing" else None
        if since is not None and (now - float(since)) / 60 > limit():
            out.append("fault line: the card %s has been in the hands of %s for %d minutes, past the %d of flow.card_minutes. Cut it "
                       "smaller, or record what blocks it with p8 need." % (cid, c.get("owner"), (now - float(since)) / 60, limit()))
    return out

def queued_behind(c: Card, cards: dict[str, Card]) -> list[str]:
    """The cards in play that hold a contract an open card was cut with. It cannot be claimed before they close."""
    return [h.card for h in contracts_held_elsewhere("", c.get("contract") or [], cards)] if c.get("status") == "open" else []

def still_waits(c: Card, cards: dict[str, Card]) -> list[str]:
    """The cards a waiting card named that are not done yet."""
    return [w for w in c.get("waits_on", []) if cards.get(w, {}).get("status") != "done"]

def notes(cid: str, c: Card, cards: dict[str, Card], accept: str | None) -> list[str]:
    """What the board says under a card: what closes a card in play, the card an open one is queued behind, and
    the cards a waiting one waits on. None of these is a fault."""
    out = ["Accept: %s" % accept] if accept and c.get("status") == "doing" else []
    out += ["queued behind %s" % ", ".join(dict.fromkeys(queued_behind(c, cards)))] if queued_behind(c, cards) else []
    if c.get("status") == "waiting" and still_waits(c, cards):
        out.append("waiting on %s: %s" % (", ".join(still_waits(c, cards)), c.get("waits_why")))
    return out

def idle_cards(cards: dict[str, Card]) -> list[str]:
    """One line for each open card that no agent has and no card in play stands before, and one for each waiting
    card whose wait is over. The founding cards are worked in order, so only the next of them can be idle."""
    ahead = founding_ahead(cards, schematic())
    return ["fault line: the card %s is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park." % cid
            for cid, c in sorted(cards.items()) if c.get("status") == "open" and cid not in ahead and not queued_behind(c, cards)] + [
            "fault line: the card %s waited on %s and all of them are done. Take it up again: p8 claim %s --agent %s" % (
                cid, ", ".join(c.get("waits_on", [])), cid, c.get("owner") or "<agent>")
            for cid, c in sorted(cards.items()) if c.get("status") == "waiting" and not still_waits(c, cards)]

def unclaimed(found: list[Need], now: float) -> dict[str, list[Need]]:
    """The needs nobody took within the limit, under the file each asks for. A need that names no file is under ""."""
    waiting: dict[str, list[Need]] = {}
    for n in found:
        if not n.taken_by and (now - n.t) / 60 > limit():
            waiting.setdefault(n.path or "", []).append(n)
    return waiting

def late_needs(cards: dict[str, Card], found: list[Need], now: float, nested: tuple[str, ...]) -> list[str]:
    """One line for each file whose needs nobody took within the limit, with who holds the file and the minutes.
    nested is the folders of the projects nested in this one, as the shared folder was last read."""
    waiting = unclaimed(found, now)
    doing = {k: c for k, c in cards.items() if c.get("status") == "doing"}
    return ["fault line: %s on %s, %s, unclaimed for %d minutes, past the %d of flow.card_minutes. Asked by %s.%s" % (
        "1 need" if len(ns) == 1 else "%d needs" % len(ns), path or "no named file", place(path, doing, nested),
        (now - min(n.t for n in ns)) / 60, limit(), ", ".join(sorted({n.agent for n in ns})),
        " Take it: p8 take %s --agent <you>" % path if path else "") for path, ns in sorted(waiting.items())]

def place(path: str, doing: dict[str, Card], nested: tuple[str, ...] | None = None) -> str:
    """Where a file that is asked for falls, in the words of a fault line: among the nested projects given, or those
    in the folder now when none are given."""
    cid, holder = owner_of(path, doing) if path else (None, None)
    if cid and path in leased(doing[cid]):
        return "leased by %s on card %s" % (holder, cid)
    if cid:
        return "in the module %s, where card %s (%s) works" % (module_of_path(path), cid, holder)
    inside = nested_in(path, nested) if path else None
    if inside:
        return "inside the nested project %s, whose own board holds it" % inside
    module = module_of_path(path) if path else None
    return "in the module %s, which nobody holds" % module if module else "in no module"

def flags(cards: dict[str, Card], found: list[Need], now: float, read: Ground | None = None) -> list[str]:
    """Every fault line of the board: a module with two holders, a file edited in place, a trunk commit the record never heard of, a card in
    hand too long, an open card nobody has, a need nobody took, and a trunk whose own tests are past the time budget. The time is given, so
    the same board can be read as it will stand later. read is the shared folder as last read, given by a board event
    that kept it; without it the folder is read now."""
    g = read or ground(fresh=True)
    return (fault_lines(cards) + in_place_lines(cards, g.edited) + unheard_lines(cards) + late_cards(cards, now) + idle_cards(cards)
            + late_needs(cards, found, now, g.nested) + slow_trunk())
