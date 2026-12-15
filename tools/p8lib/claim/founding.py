"""What a card says to the agent that takes it, as the schematic draws it."""
from __future__ import annotations

from p8lib.gitio import Json
from p8lib.record import Card

def drawn(cid: str, s: Json) -> Card:
    """The card as the schematic draws it, with whatever it says to its agent. Nothing when it is not drawn."""
    found: Card = next((c for c in s["cards"] if c["id"] == cid), {})
    return found

def card_lines(c: Card) -> list[str]:
    """What a card tells the agent that claims it: what to do, in order, the rule it is done under and what closes it.
    A card that says none of these gives no line."""
    do: list[str] = c.get("do", [])
    out = ["Do:"] + ["  %d. %s" % (n, step) for n, step in enumerate(do, 1)] if do else []
    out += ["Rule: %s" % c["rule"]] if c.get("rule") else []
    return out + (["Accept: %s" % c["accept"]] if c.get("accept") else [])
