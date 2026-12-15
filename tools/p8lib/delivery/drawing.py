"""Cards in the schematic: how one is drawn. How the cards two teams drew apart are kept together is p8b follow's."""
from __future__ import annotations

import json

from p8lib.record import Card

PATH = ".p8/schematic.json"

def with_card(text: str, card: Card, after: str | None, gone: list[Card]) -> str:
    """The schematic with one more card, after the card named or at the end, and without the cards that are gone,
    written as it was written before. A card somebody has drawn another way since stays. A schematic that already
    draws the new card comes back as it is."""
    s = json.loads(text)
    ids = [c["id"] for c in s["cards"]]
    if card["id"] in ids:
        return text
    s["cards"].insert(ids.index(after) + 1 if after in ids else len(ids), card)
    s["cards"] = [c for c in s["cards"] if c not in gone]
    second = text.split("\n", 2)[1] if text.count("\n") > 1 else " "
    return json.dumps(s, indent=(len(second) - len(second.lstrip())) or 1, ensure_ascii=text.isascii()) + "\n"
