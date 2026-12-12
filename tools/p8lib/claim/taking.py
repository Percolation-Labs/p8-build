"""What a coordinator does with needs: read them by file, and take every need on a file in one step."""
from __future__ import annotations

import json, sys, time
from typing import Callable

from p8lib.gitio import Args, Json, blob_at, git
from p8lib.record import Card, all_cards, card_path, read_card, record
from p8lib.record.needs import Need, Taken, needs, needs_file, taken_on
from p8lib.sync import sync
from p8lib.jurisdiction import module_of_path, owner_of
from p8lib.claim.cutting import draw

NO_PATH = "(no file named)"

def state(n: Need) -> str:
    """Where one need stands, in a few words."""
    if n.answered_in:
        return "answered by %s in %s: %s" % (n.taken_by, n.answered_in, n.verdict)
    if n.taken_by:
        return "taken by %s%s" % (n.taken_by, " on card %s" % n.card if n.card else "")
    return "unclaimed"

def by_file(found: list[Need], cards: dict[str, Card]) -> list[dict[str, Json]]:
    """Needs grouped by the file they ask for, each file with the module that owns it and who holds that module."""
    doing = {k: c for k, c in cards.items() if c.get("status") == "doing"}
    groups: dict[str, list[Need]] = {}
    for n in found:
        groups.setdefault(n.path or NO_PATH, []).append(n)
    out: list[dict[str, Json]] = []
    for path, ns in sorted(groups.items()):
        cid, holder = owner_of(path, doing) if path != NO_PATH else (None, None)
        out.append({"path": path, "module": module_of_path(path) if path != NO_PATH else None, "card": cid, "holder": holder,
                    "needs": [{"agent": n.agent, "why": n.why, "t": n.t, "state": state(n), "taken_by": n.taken_by, "card": n.card,
                               "answered_in": n.answered_in, "verdict": n.verdict} for n in ns]})
    return out

def show(groups: list[dict[str, Json]], with_state: bool) -> None:
    """Print the needs under each file, and where each stands when the taken ones are shown too."""
    for g in groups:
        held = "held by %s on card %s" % (g["holder"], g["card"]) if g["card"] else "nobody holds it"
        print("%s: %s" % (g["path"], "module %s, %s" % (g["module"], held) if g["module"] else "in no module"))
        for n in g["needs"]:
            when = time.strftime("%H:%M", time.gmtime(n["t"]))
            print("  %s at %s: %s%s" % (n["agent"], when, n["why"], " [%s]" % n["state"] if with_state else ""))

def cmd_needs(a: Args) -> None:
    """Every unclaimed need, grouped by the file it asks for, with the module that owns the file and who holds it. With
    --all, the needs already taken or answered as well, with who took them. With --json, the same as JSON."""
    sync()
    found = [n for n in needs() if a.all or not n.taken_by]
    groups = by_file(found, all_cards())
    if a.json:
        print(json.dumps(groups, indent=1))
        return
    show(groups, a.all)
    if not found:
        print("no needs on the record" if a.all else "no unclaimed needs")
    else:
        print("%d needs on %d files%s" % (len(found), len(groups), "" if a.all else ", none of them taken. Take a file's needs with p8 take <path> --agent <you>"))

def new_card(module: str, path: str, free: list[Need], cards: dict[str, Card]) -> Card:
    """A card for the module that owns a file, made from the needs on that file. Its id comes from the module."""
    cid, k = "needs-" + module, 1
    while cid in cards:
        k += 1
        cid = "needs-%s-%d" % (module, k)
    title = "Answer the needs on %s: %s" % (path, "; ".join("%s: %s" % (n.agent, n.why) for n in free))
    return {"id": cid, "module": module, "title": title if len(title) <= 160 else title[:157] + "...", "surface": [module],
            "status": "open", "owner": None, "opened_for": path}

def card_for(a: Args, free: list[Need]) -> tuple[str | None, Card | None]:
    """The card the needs go on: the one given, or the one in whose hands the owning module is, or an open card
    already cut for that module, or a new one. The new card comes back to be written with the take."""
    cards = all_cards()
    if a.card:
        if a.card not in cards:
            sys.exit("p8: no such card " + a.card)
        return a.card, None
    module = module_of_path(a.path)
    if module is None:
        return None, None
    held = owner_of(a.path, {k: c for k, c in cards.items() if c.get("status") == "doing"})[0]
    waiting = next((k for k, c in sorted(cards.items()) if c.get("status") == "open" and module in c.get("surface", [])), None)
    if held or waiting:
        return held or waiting, None
    card = new_card(module, a.path, free, cards)
    return card["id"], card

def lost(a: Args, on_path: list[Need]) -> None:
    """Say who has the needs on a path and end with status 3, as a claim does on an occupied card."""
    if not on_path:
        sys.exit("p8: no needs are recorded on %s. p8 needs lists the files that have some." % a.path)
    n = on_path[-1]
    print("taken by %s%s. They answer these needs, so take other work." % (n.taken_by, " on card %s" % n.card if n.card else ""))
    sys.exit(3)

def blob(data: Json) -> str:
    """The blob of a value written as JSON."""
    return git("hash-object", "-w", "--stdin", inp=json.dumps(data, sort_keys=True, indent=1) + "\n").stdout.strip()

def report(a: Args, count: int, cid: str | None, opened: Card | None) -> None:
    """Say what a take did and what the coordinator does next."""
    print("took %d needs on %s for %s" % (count, a.path, a.agent))
    if opened:
        print("opened card %s for the module %s. Put an agent on it: p8 claim %s --agent <agent>" % (cid, opened["module"], cid))
    elif cid:
        print("attached to card %s" % cid)
    else:
        print("%s is in no module, so no card was opened. Give one with --card, or draw the file into the schematic." % a.path)
    print("They close when a commit %s carries a line 'Answers: <agent>: <what>: taken in' or ': refused, <reason>'." % (
        "on card %s" % cid if cid else "by %s" % a.agent))

def held_by_me(a: Args, free: list[Need]) -> bool:
    """Whether the board, once in step with origin, still says this agent took these needs."""
    sync()  # if another device took them first, my take is dropped here
    now = taken_on(a.path)[1]
    return all(now.get(n.key, {}).get("by") == a.agent for n in free)

def put(a: Args, sha: str | None, held: Taken, free: list[Need], cid: str | None, opened: Card | None) -> bool:
    """Write the take on the board with the card it opens, as one message. It loses if the needs on this path were
    taken meanwhile or the card was opened meanwhile."""
    mine: Taken = {n.key: {"by": a.agent, "card": cid, "at": round(time.time(), 3)} for n in free}
    files = {needs_file(a.path): blob({"path": a.path, "taken": {**held, **mine}})}
    new = card_path(opened["id"]) if opened else None
    if opened and new:
        files[new] = blob(opened)
    unmoved: Callable[[str | None], bool] = lambda t: blob_at(t, needs_file(a.path)) == sha and (new is None or blob_at(t, new) is None)
    return record("take", _files=files, _guard=unmoved, agent=a.agent, path=a.path, card=cid, needs=len(free), opened=bool(opened))

def cmd_take(a: Args) -> None:
    """Take every unclaimed need on one file in one step. The first take to reach the board holds them and any other
    is told who does. They go on the card given, or on the card that has the owning module, or a card is opened for it."""
    sync()
    for _ in range(20):
        sha, held = taken_on(a.path)
        on_path = [n for n in needs() if n.path == a.path]
        free = [n for n in on_path if n.key not in held]
        if not free:
            lost(a, on_path)
        cid, opened = card_for(a, free)
        if put(a, sha, held, free, cid, opened):
            if not held_by_me(a, free):
                lost(a, [n for n in needs() if n.path == a.path])
            if opened:  # the card is drawn as a cut draws it, so the schematic and the board agree
                draw({k: opened[k] for k in ("id", "module", "title", "surface")}, None, a.agent)
            report(a, len(free), cid, opened)
            return
        time.sleep(0.05)
    sys.exit("p8: could not take the needs, the board kept changing")
