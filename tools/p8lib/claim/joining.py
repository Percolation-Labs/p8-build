"""The join: when a contract that other modules use changes and they are built, the card for the module that wires them opens."""
from __future__ import annotations

import os

from p8lib.gitio import Args, Json, PKG, git, schematic
from p8lib.jurisdiction import owners
from p8lib.record import Card, all_cards, write_card

def contract_of(module: str) -> str:
    """How the path of a module's contract starts: <package>/<module>/interface.*"""
    return "%s/%s/interface." % (PKG, module)

def files_at(commit: str) -> list[str]:
    """Every file of the project at a commit. None when there is no such commit, as before the first one."""
    return git("ls-tree", "-r", "--name-only", commit, check=False).stdout.splitlines()

def built(files: list[str], s: Json) -> set[str]:
    """The modules these files implement: each that owns one which is neither a contract nor a test."""
    made = [f for f in files if not f.startswith("tests/") and not os.path.basename(f).startswith("interface.")]
    return {m for f in made for m in owners(f, s["modules"])}

def users_of_contracts(files: list[str], join: str, s: Json) -> dict[str, list[str]]:
    """Each module with a contract among these files that something uses, with its users, as the arrows say. A
    contract nothing uses joins nothing."""
    users = {m["id"]: sorted(x for x, y in s.get("arrows", []) if y == m["id"]) for m in s["modules"]}
    return {m: who for m, who in users.items() if who and m != join and any(f.startswith(contract_of(m)) for f in files)}

def joined(paths: list[str], join: str, s: Json) -> tuple[dict[str, list[str]], list[str]]:
    """The contracts the last commit makes work for the join, each with its users, and the modules not built yet that
    keep a contract it changed waiting. There is something to join once the contract's module and all its users are
    built, so it is the commit that changes a contract or the one that builds the last of them, whichever is later."""
    now = files_at("HEAD")
    have, had = built(now, s), built(files_at("HEAD^"), s)
    ready: dict[str, list[str]] = {}
    missing: list[str] = []
    for m, users in users_of_contracts(now, join, s).items():
        parts, changed = {m, *users} - {join}, any(p.startswith(contract_of(m)) for p in paths)
        if changed and parts - have:
            missing += sorted(parts - have)
        elif not parts - have and (changed or parts - had):
            ready[m] = users
    return ready, sorted(set(missing))

def join_card(join: str, changed: dict[str, list[str]], cards: dict[str, Card]) -> Card:
    """A card for the join module, named after the contracts it wires and saying who uses them."""
    cid, k = "join-" + "-".join(sorted(changed)), 1
    while cid in cards:
        k += 1
        cid = "join-%s-%d" % ("-".join(sorted(changed)), k)
    why = "; ".join("%s is used by %s" % (m, ", ".join(users)) for m, users in sorted(changed.items()))
    return {"id": cid, "module": join, "title": "The %s wires a contract to its users: %s" % (join, why), "surface": [join],
            "status": "open", "owner": None}

def open_join(a: Args, paths: list[str]) -> None:
    """After a commit that gave the join something to wire: open a card for the composition module, unless a card in
    play already has that module. Two features that both wait on the join then find its card on the board, in the same
    step that made them wait. While a module of it is not built there is nothing to wire, and a card for it could
    not be closed, so none is opened and the commit says what the join waits for."""
    s = schematic()
    join = next((m["id"] for m in s["modules"] if m.get("layer") == "composition"), None)
    if join is None:
        return
    ready, missing = joined(paths, join, s)
    if missing:
        print("no join card yet, because these are not built: %s. The commit that builds the last of what a contract joins opens "
              "the card for %s." % (", ".join(missing), join))
    if not ready:
        return
    cards, what = all_cards(), ", ".join(sorted(ready))
    held = next((k for k, c in sorted(cards.items()) if c.get("status") in ("open", "doing") and join in c.get("surface", [])), None)
    if held:
        if held != a.card:
            print("%s and what uses it can be joined. The join %s is on card %s, %s." % (what, join, held,
                  "held by %s" % cards[held].get("owner") if cards[held].get("owner") else "open, so put an agent on it"))
        return
    card = join_card(join, ready, cards)
    if write_card(card["id"], card, None, "open", why="a commit on %s made work for the join: %s" % (a.card, what)):
        print("opened card %s: %s and what uses it are built, and the join %s wires them. Put an agent on it: p8 claim %s --agent <agent>" % (
            card["id"], what, join, card["id"]))
