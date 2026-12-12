"""Cards in the schematic: how one is drawn, and how the cards two teams drew apart are kept together."""
from __future__ import annotations

import json

from p8lib.gitio import Json, PREFIX, git
from p8lib.record import Card

PATH = ".p8/schematic.json"

def with_card(text: str, card: Card, after: str | None) -> str:
    """The schematic with one more card, after the card named or at the end, written as it was written before. A
    schematic that already draws the card comes back as it is."""
    s = json.loads(text)
    ids = [c["id"] for c in s["cards"]]
    if card["id"] in ids:
        return text
    s["cards"].insert(ids.index(after) + 1 if after in ids else len(ids), card)
    second = text.split("\n", 2)[1] if text.count("\n") > 1 else " "
    return json.dumps(s, indent=(len(second) - len(second.lstrip())) or 1, ensure_ascii=text.isascii()) + "\n"

def schematic_at(commit: str) -> tuple[str, Json]:
    """The schematic a commit holds, as it is written and as it reads."""
    text = git("cat-file", "-p", "%s:%s" % (commit, PREFIX + PATH)).stdout
    return text, json.loads(text)

def cards_kept(commit: str, onto: str) -> str | None:
    """The blob of the schematic of one commit with the cards another commit drew added to it, or None when that
    commit did more to the schematic than draw cards. Two teams that each cut a card both write at the end of one
    list, so Git sees one place changed twice where nothing disagrees. The same card drawn two ways does disagree."""
    was, mine = schematic_at(commit + "^")[1], schematic_at(commit)[1]
    text, theirs = schematic_at(onto)
    known = [c["id"] for c in was["cards"]]
    added = [c for c in mine["cards"] if c["id"] not in known]
    if {**mine, "cards": [c for c in mine["cards"] if c["id"] in known]} != was:
        return None
    if any(c["id"] == t["id"] and c != t for c in added for t in theirs["cards"]):
        return None
    for c in added:
        text = with_card(text, c, None)
    return git("hash-object", "-w", "--stdin", inp=text).stdout.strip()
