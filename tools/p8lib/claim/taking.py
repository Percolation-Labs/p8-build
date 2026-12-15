"""What a coordinator does with needs: read them by file, as the core prints them, and take every need on a file in one step."""
from __future__ import annotations

import json, sys, time
from urllib.parse import quote

from p8lib.gitio import Args, Json, PROJECT, blob_at, git, tip
from p8lib.check import core_says
from p8lib.record import Card, Unchanged, all_cards, card_path, read_card, record
from p8lib.sync import sync
from p8lib.jurisdiction import module_of_path, owner_of
from p8lib.claim.waits import Need, installed_answers, needs_now, passed_on

Taken = dict[str, dict[str, Json]]   # the needs taken on one path: the key of each need, with who took it, for which card and when, and how it was closed

NO_PATH = "(no file named)"

def needs_file(path: str | None) -> str:
    """Where the board keeps who took the needs on one path. Two takers change the same file, so only one wins. The
    raw @ of a need with no path cannot collide with a real path, whose @ is escaped."""
    return "%s/needs/%s.json" % (PROJECT, quote(path, safe="") if path else "@unfiled")

def taken_on(path: str | None) -> tuple[str | None, Taken]:
    """The needs taken on one path, with the blob they were read from."""
    sha = blob_at(tip(), needs_file(path))
    if not sha:
        return None, {}
    held: Taken = json.loads(git("cat-file", "-p", sha).stdout).get("taken", {})
    return sha, held

def cmd_needs(a: Args) -> None:
    """Every need nobody took that is still waited for, grouped by the file it asks for, with the module that owns the file
    and who holds it, and each need under the name an Answers line gives it. A need waits for nobody once who asked
    opened the file or finished its cards. With --all, every need on the record and where it stands. With --json, the
    same as JSON. With --take [PATH] an agent takes needs, and with --close NEED... it closes them, as their own
    docstrings below say."""
    if a.take is not None or a.close:
        if not a.agent:
            sys.exit("p8: say who you are: --agent <you>")
        from p8lib.claim.closing import close_needs  # it builds on this module, so it is read only when asked
        return take(Args(**{**vars(a), "path": a.take or None})) if a.take is not None else close_needs(Args(**{**vars(a), "needs": a.close}))
    sync()
    r = core_says(["needs"] + ["--all"] * bool(a.all) + ["--json"] * bool(a.json), or_installed=True) or installed_answers(sys.argv[1:])
    passed_on(r)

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
    n = next((n for n in reversed(on_path) if n.taken_by), None)
    if n is None:
        sys.exit("p8: nobody waits for the needs on %s any more. p8 needs --all says why. Take one all the same with p8 needs --take --need <id>." % a.path)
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
    named = [n for n in needs_now() if n.id == a.need and (a.path is None or n.path == a.path)]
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
    unmoved: Unchanged = {needs_file(a.path): sha, **({new: None} if new else {})}
    if cid is None:
        return record("note", _files=files, _unchanged=unmoved, agent=a.agent, **said_of(a, free))
    return record("take", _files=files, _unchanged=unmoved, agent=a.agent, path=a.path, card=cid, needs=len(free), opened=bool(opened))

def requested(a: Args) -> list[Need]:
    """Read the selected needs again after a board race, never an unrelated need on the same path."""
    return [n for n in needs_now() if n.path == a.path and (not a.need or n.id == a.need)]


def draw(card: Card, agent: str) -> None:
    """Draw a card the take opened in the schematic, with its commit, as p8b cut draws one."""
    r = core_says(["draw", card["id"], "--module", card["module"], "--title", card["title"], "--surface", ",".join(card["surface"]), "--agent", agent])
    if r is None or r.returncode:
        sys.exit(r.stderr.strip() if r else "p8: no p8b that draws came with this tool, so the card is on the board and not drawn")

def take(a: Args) -> None:
    """Take the needs on a file, or one need by --need <id> without a path, including a need posted only as words.
    Supplying both a path and an id must name the same need. The first take to reach the board holds it and any
    other is told who does. With --card it is attached to that card; a named file can choose or open its module's
    card. A pathless need without --card is answered by its taker."""
    sync()
    resolve(a)
    for _ in range(20):
        sha, held = taken_on(a.path)
        on_path = requested(a)
        free = [n for n in on_path if n.key not in held and (a.need or n.waited_on)]
        if not free:
            lost(a, on_path)
        cid, opened = card_for(a, free)
        if put(a, sha, held, free, cid, opened):
            if not held_by_me(a, free):
                lost(a, requested(a))
            if opened:  # the card is drawn as a cut draws it, so the schematic and the board agree
                draw(opened, a.agent)
            report(a, free, cid, opened)
            return
        time.sleep(0.05)
    sys.exit("p8: could not take the needs, the board kept changing")
