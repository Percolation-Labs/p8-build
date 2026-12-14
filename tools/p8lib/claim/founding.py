"""What a card says to the agent that takes it, and the one place where a claim waits for a person: the founding."""
from __future__ import annotations

import sys

from p8lib.gitio import Json
from p8lib.record import Card

ACCEPTANCE = "6-acceptance"    # the founding card at which a person accepts the project by name
LAST = "7-first-cards"         # the founding card after it, which cuts the first building cards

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

def founding(s: Json) -> list[str]:
    """The founding cards of a schematic, in order: every card up to the acceptance, then the one that cuts the first
    building cards. A schematic with no acceptance card was not started from a name alone and has none."""
    ids = [c["id"] for c in s["cards"]]
    return ids[:ids.index(ACCEPTANCE) + 1] + [LAST] if ACCEPTANCE in ids else []

def founding_ahead(cards: dict[str, Card], s: Json) -> list[str]:
    """The founding cards whose turn has not come. They are worked in order, so every one after the first that is
    not done waits for it. A parked card is worked by nobody and holds no turn."""
    return [cid for cid in founding(s) if cid in cards and cards[cid].get("status") not in ("done", "parked")][1:]

def refuse_unfounded(cid: str, s: Json) -> None:
    """Refuse the claim of every card but the founding cards up to the acceptance while the founding is not signed
    off, whether the schematic draws the card or the board opened it by itself, as it opens a join. A schematic
    with no acceptance card was not started from a name alone and is never stopped here."""
    ids = [c["id"] for c in s["cards"]]
    if ACCEPTANCE not in ids or cid in ids[:ids.index(ACCEPTANCE) + 1]:
        return
    if not str(s.get("status", "")).startswith("Signed off"):
        sys.exit("p8: the founding of %s is not accepted yet, so %s cannot be claimed. The person accepts it at the card %s: "
                 "p8 init . --accept shows what they accept." % (s["name"], cid, ACCEPTANCE))
