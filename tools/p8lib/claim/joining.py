"""The join: when a contract that other modules use changes, the card for the module that builds them opens in the same step."""
from __future__ import annotations

import os

from p8lib.gitio import Args, Json, PKG, schematic
from p8lib.record import Card, all_cards, write_card

def contracts_changed(paths: list[str], s: Json) -> dict[str, list[str]]:
    """The modules whose interface is among these files, each with the modules that use it, as the arrows say. An
    interface is the file <package>/<module>/interface.*, and one that nothing uses joins nothing."""
    out: dict[str, list[str]] = {}
    for m in s["modules"]:
        home = "%s/%s/interface." % (PKG, m["id"])
        users = sorted(x for x, y in s.get("arrows", []) if y == m["id"])
        if users and any(p.startswith(home) for p in paths):
            out[m["id"]] = users
    return out

def join_card(join: str, changed: dict[str, list[str]], cards: dict[str, Card]) -> Card:
    """A card for the join module, named after the contracts that changed and saying who uses them."""
    cid, k = "join-" + "-".join(sorted(changed)), 1
    while cid in cards:
        k += 1
        cid = "join-%s-%d" % ("-".join(sorted(changed)), k)
    why = "; ".join("%s is used by %s" % (m, ", ".join(users)) for m, users in sorted(changed.items()))
    return {"id": cid, "module": join, "title": "The %s builds the users of a changed contract: %s" % (join, why), "surface": [join],
            "status": "open", "owner": None}

def open_join(a: Args, paths: list[str]) -> None:
    """After a commit: if it changed a contract that other modules use, open a card for the composition module that
    builds those users, unless a card in play already has that module. Two features that both wait on the join then
    find its card on the board, in the same step that made them wait."""
    s = schematic()
    changed = contracts_changed(paths, s)
    join = next((m["id"] for m in s["modules"] if m.get("layer") == "composition"), None)
    if not changed or join is None:
        return
    cards = all_cards()
    held = next((k for k, c in sorted(cards.items()) if c.get("status") in ("open", "doing") and join in c.get("surface", [])), None)
    if held:
        if held != a.card:
            print("the contract of %s changed. The join %s is on card %s, %s." % (", ".join(sorted(changed)), join, held,
                  "held by %s" % cards[held].get("owner") if cards[held].get("owner") else "open, so put an agent on it"))
        return
    card = join_card(join, changed, cards)
    if write_card(card["id"], card, None, "open", why="a commit on %s changed the contract of %s" % (a.card, ", ".join(sorted(changed)))):
        print("opened card %s: the contract of %s changed and the join %s builds what uses it. Put an agent on it: p8 claim %s --agent <agent>" % (
            card["id"], ", ".join(sorted(changed)), join, card["id"]))
