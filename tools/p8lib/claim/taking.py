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
    if n.closed_by:
        return "answered in %s, closed by %s" % (n.answered_in[:8], n.closed_by) if n.answered_in else "closed by %s: %s" % (n.closed_by, n.reason)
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
                    "needs": [{"id": n.id, "agent": n.agent, "why": n.why, "t": n.t, "state": state(n), "taken_by": n.taken_by,
                               "card": n.card, "answered_in": n.answered_in, "verdict": n.verdict,
                               "closed_by": n.closed_by, "reason": n.reason} for n in ns]})
    return out

def show(groups: list[dict[str, Json]], with_state: bool) -> None:
    """Print the needs under each file, each with the name an Answers line gives it, and where each stands when the
    taken ones are shown too."""
    for g in groups:
        held = "held by %s on card %s" % (g["holder"], g["card"]) if g["card"] else "nobody holds it"
        print("%s: %s" % (g["path"], "module %s, %s" % (g["module"], held) if g["module"] else "in no module"))
        for n in g["needs"]:
            when = time.strftime("%H:%M", time.gmtime(n["t"]))
            print("  %s %s at %s: %s%s" % (n["id"], n["agent"], when, n["why"], " [%s]" % n["state"] if with_state else ""))

def cmd_needs(a: Args) -> None:
    """Every unclaimed need, grouped by the file it asks for, with the module that owns the file and who holds it, and
    each need under the name an Answers line gives it. With --all, the needs already taken or answered as well, with
    who took them. With --json, the same as JSON."""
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
        print("%d needs on %d files%s" % (len(found), len(groups), "" if a.all else ", none of them taken. Take a file's needs with p8 take <path> --agent <you>, or one with p8 take --need <id> --agent <you>"))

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
    if a.path is None:
        return None, None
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

def resolve(a: Args) -> None:
    """A stable need id selects its recorded path, including no path. Supplying both must identify the same need."""
    if not a.need:
        if a.path is None:
            sys.exit("p8: give a file path or --need <id>. p8 needs lists the ids.")
        return
    named = [n for n in needs() if n.id == a.need and (a.path is None or n.path == a.path)]
    if not named:
        sys.exit("p8: no need %s%s. p8 needs --all lists the ids." % (a.need, " on " + a.path if a.path is not None else ""))
    if len(named) != 1:
        sys.exit("p8: %s names more than one need. Give its file path to identify one." % a.need)
    a.path = named[0].path

def report(a: Args, took: list[Need], cid: str | None, opened: Card | None) -> None:
    """Say what a take did and what the coordinator does next."""
    print("took %d needs on %s for %s: %s" % (len(took), a.path or NO_PATH, a.agent, ", ".join(n.id for n in took)))
    if opened:
        print("opened card %s for the module %s. Put an agent on it: p8 claim %s --agent <agent>" % (cid, opened["module"], cid))
    elif cid:
        print("attached to card %s" % cid)
    elif a.path is None:
        print("No card attached. An Answers line in your own commit can close this need.")
    else:
        print("%s is in no module, so no card was opened. Give one with --card, or draw the file into the schematic." % a.path)
    for n in took:
        print("%s closes when a commit %s carries 'Answers: %s (%s): <what>: taken in' or ': refused, <reason>'. A line "
              "that names no need answers the oldest one it reaches, and no other." % (
                  n.id, "on card %s" % cid if cid else "by %s" % a.agent, n.agent, n.id))

def held_by_me(a: Args, free: list[Need]) -> bool:
    """Whether the board, once in step with origin, still says this agent took these needs."""
    sync()  # if another device took them first, my take is dropped here
    now = taken_on(a.path)[1]
    return all(now.get(n.key, {}).get("by") == a.agent for n in free)

def said_of(a: Args, free: list[Need]) -> dict[str, Json]:
    """What the record says of a take that attaches its needs to no card. The event take names a card, and a p8 up to
    0.0.19 reads no board that holds one without, so this is a note, as a closed need is: to the agent that asked, when
    it is one. Who took what stands in the file of the needs either way."""
    asked = sorted({n.agent for n in free})
    words = "; ".join("%s (%s)" % (n.id, n.why if len(n.why) <= 100 else n.why[:97] + "...") for n in free)
    to = {"to": asked[0]} if len(asked) == 1 else {}
    return {"text": "took %s on %s, asked by %s, with no card: an Answers line in a commit of %s closes it" % (
        words, a.path or NO_PATH, ", ".join(asked), a.agent), **to}

def put(a: Args, sha: str | None, held: Taken, free: list[Need], cid: str | None, opened: Card | None) -> bool:
    """Write the take on the board with the card it opens, as one message. It loses if the needs on this path were
    taken meanwhile or the card was opened meanwhile."""
    mine: Taken = {n.key: {"by": a.agent, "card": cid, "at": round(time.time(), 3)} for n in free}
    files = {needs_file(a.path): blob({"path": a.path, "taken": {**held, **mine}})}
    new = card_path(opened["id"]) if opened else None
    if opened and new:
        files[new] = blob(opened)
    unmoved: Callable[[str | None], bool] = lambda t: blob_at(t, needs_file(a.path)) == sha and (new is None or blob_at(t, new) is None)
    if cid is None:
        return record("note", _files=files, _guard=unmoved, agent=a.agent, **said_of(a, free))
    return record("take", _files=files, _guard=unmoved, agent=a.agent, path=a.path, card=cid, needs=len(free), opened=bool(opened))

def requested(a: Args) -> list[Need]:
    """Read the selected needs again after a board race, never an unrelated need on the same path."""
    return [n for n in needs() if n.path == a.path and (not a.need or n.id == a.need)]


def cmd_take(a: Args) -> None:
    """Take the needs on a file, or one need by --need <id> without a path, including a need posted only as words.
    Supplying both a path and an id must name the same need. The first take to reach the board holds it and any
    other is told who does. With --card it is attached to that card; a named file can choose or open its module's
    card. A pathless need without --card is answered by its taker."""
    sync()
    resolve(a)
    for _ in range(20):
        sha, held = taken_on(a.path)
        on_path = requested(a)
        free = [n for n in on_path if n.key not in held]
        if not free:
            lost(a, on_path)
        cid, opened = card_for(a, free)
        if put(a, sha, held, free, cid, opened):
            if not held_by_me(a, free):
                lost(a, requested(a))
            if opened:  # the card is drawn as a cut draws it, so the schematic and the board agree
                draw({k: opened[k] for k in ("id", "module", "title", "surface")}, None, a.agent)
            report(a, free, cid, opened)
            return
        time.sleep(0.05)
    sys.exit("p8: could not take the needs, the board kept changing")
