"""Cards in the schematic: how one is drawn, and how the cards two teams drew apart are kept together."""
from __future__ import annotations

import json

from p8lib.gitio import Json, PREFIX, git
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

def schematic_at(commit: str) -> tuple[str, Json]:
    """The schematic a commit holds, as it is written and as it reads."""
    text = git("cat-file", "-p", "%s:%s" % (commit, PREFIX + PATH)).stdout
    return text, json.loads(text)

def cut_of(was: Json, mine: Json) -> tuple[list[Card], list[Card]] | None:
    """The cards that one commit drew and the ones it took out, or None when it did more to the schematic than a cut does."""
    had, has = [c["id"] for c in was["cards"]], [c["id"] for c in mine["cards"]]
    added, gone = [c for c in mine["cards"] if c["id"] not in had], [c for c in was["cards"] if c["id"] not in has]
    same = {**mine, "cards": [c for c in mine["cards"] if c not in added]} == {**was, "cards": [c for c in was["cards"] if c not in gone]}
    return (added, gone) if added and same else None

def cards_kept(commit: str, onto: str) -> str | None:
    """The blob of the schematic of one commit with the cards another commit drew added to it and the finished ones
    it took out gone, or None when that commit did more to the schematic than a cut does. Two teams that each cut a
    card both write in one list, so Git sees one place changed twice where nothing disagrees. The same card drawn
    two ways does disagree."""
    was, mine = schematic_at(commit + "^")[1], schematic_at(commit)[1]
    text, theirs = schematic_at(onto)
    cut = cut_of(was, mine)
    if cut is None or any(c["id"] == t["id"] and c != t for c in cut[0] + cut[1] for t in theirs["cards"]):
        return None
    added, gone = cut
    for c in added:
        text = with_card(text, c, None, gone)
    return git("hash-object", "-w", "--stdin", inp=text).stdout.strip()
