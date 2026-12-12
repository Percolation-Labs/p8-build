"""The scratch space of a card: where its files are edited, and the one step that puts them in the shared folder."""
from __future__ import annotations

import json, os, shutil, sys, time
from dataclasses import asdict, dataclass

from p8lib.gitio import Args, P8DIR, PROJECT, ROOT, git, tip
from p8lib.record import Card, event, held_card
from p8lib.settings import PUT, setting
from p8lib.jurisdiction import changed_paths, in_box, lost_to, module_of_path, owner_of
from p8lib.delivery.landing import Arrival, hashes, land, landing

SCRATCH = os.path.join(P8DIR, "scratch")

GONE = "gone"                      # what a card put in place of a file it removed

@dataclass(frozen=True)
class Open:
    """One file a card has open. base is the shared version it was opened from, None for a new file. put is what
    the card last put in the shared folder and has not committed yet, None when it put nothing."""
    base: str | None
    put: str | None

def space(card: str) -> str:
    """The folder a card edits in. Git never tracks it, and it is laid out with the paths of the project."""
    return os.path.join(SCRATCH, card)

def ledger(card: str) -> dict[str, Open]:
    """Every file a card has open."""
    path = space(card) + ".json"
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return {p: Open(**o) for p, o in json.load(f).items()}

def keep(card: str, book: dict[str, Open]) -> None:
    """Write down what a card has open, whole or not at all."""
    os.makedirs(SCRATCH, exist_ok=True)
    with open(space(card) + ".new", "w") as f:
        json.dump({p: asdict(o) for p, o in sorted(book.items())}, f, indent=1)
    os.replace(space(card) + ".new", space(card) + ".json")

def release(card: str) -> list[str]:
    """Give up everything a card has open. Its ledger and its copies go, the shared folder keeps what the card put
    there, and the paths released are answered. A card that has ended holds nothing: what it left behind may not
    stand in the way of another agent."""
    gone = sorted(ledger(card))
    for p in gone:
        full = os.path.join(space(card), p)
        if os.path.lexists(full):
            os.unlink(full)
    if os.path.exists(space(card) + ".json"):
        os.unlink(space(card) + ".json")
    shutil.rmtree(space(card), ignore_errors=True)
    return gone

def cards() -> dict[str, Card]:
    """Every card on the board, read with two calls to Git, because a put has to be quick."""
    t = tip()
    names = git("ls-tree", "--full-tree", "--name-only", t, "%s/cards/" % PROJECT, check=False).stdout.split() if t else []
    text = git("show", *("%s:%s" % (t, n) for n in names)).stdout if names else ""
    out: dict[str, Card] = {}
    at, read = 0, json.JSONDecoder()
    for n in names:
        out[os.path.basename(n)[:-5]], end = read.raw_decode(text, at)
        at = len(text) - len(text[end:].lstrip())
    return out

def in_place() -> str:
    """The setting edit.in_place. flag: a file changed in the shared folder without a put is a fault line and its
    holder's commit still takes it. refuse: a commit takes only what was put. The settings module declares it with
    its default and the values it may take, and stops the tool on any other, so nothing is read or judged here."""
    found: str = setting("edit.in_place")
    return found

def not_held(cid: str, card: Card, paths: list[str]) -> list[str]:
    """One line for each file this card may not write: in no module, in a module outside its surface, or in a module
    another card took first. Only the one holder of a file's module writes it."""
    every = cards()
    doing = {k: c for k, c in every.items() if c.get("status") == "doing"}
    lost = lost_to(cid, every)
    out: list[str] = []
    for p in paths:
        module = module_of_path(p)
        other, holder = owner_of(p, {k: c for k, c in doing.items() if k != cid}) if module else (None, None)
        if module is None:
            out.append("%s: in no module, so no card can hold it" % p)
        elif module in lost or not in_box(p, card):
            held = "held by %s on card %s" % (holder, other) if other else "which your card does not hold"
            out.append("%s: in the module %s, %s" % (p, module, held))
    return out

def refuse(a: Args, lines: list[str], what: str) -> None:
    """Say why nothing was done, record it and end with status 4."""
    for line in lines:
        print(line)
    event("put_refused", agent=a.agent, card=a.card, why=lines)
    print("p8: nothing was %s. Only the holder of a file's module writes it. Ask for what you need in it: "
          'p8 need <path> --agent %s --why "..."' % (what, a.agent))
    sys.exit(4)

def cmd_open(a: Args) -> None:
    """Open files of a card's modules for editing in the card's scratch space. Each is copied there from the shared
    folder as it stands, at the same path, and a path that does not exist yet is marked as a new file. Nothing in
    the shared folder changes. It is refused whole if one path is in a module the card does not solely hold. To
    remove a file, open it and delete the copy."""
    _, card = held_card(a.card, a.agent)
    paths = list(dict.fromkeys(os.path.normpath(p) for p in a.paths))
    bad = not_held(a.card, card, paths)
    if bad:
        refuse(a, bad, "opened")
    book, found, loose = ledger(a.card), hashes(paths), set(changed_paths())
    for p in paths:
        there = os.path.join(space(a.card), p)
        if p in book:
            print("already open  %s" % there)
            continue
        os.makedirs(os.path.dirname(there), exist_ok=True)
        if found[p]:
            shutil.copy2(os.path.join(ROOT, p), there)
        # A file its holder opens as it stands in the shared folder is the holder's finished file from then on.
        book[p] = Open(found[p], found[p] if p in loose else None)
        print("%s  %s" % ("opened" if found[p] else "new   ", there))
    keep(a.card, book)
    print("Edit there. Run it over everyone's finished files: p8 try %s --agent %s -- <command>" % (a.card, a.agent))
    print("Put it in the shared folder in one step: p8 put %s --agent %s" % (a.card, a.agent))

def put_file(path: str, data: bytes) -> None:
    """Put one file a command wrote into the shared folder: whole, in one step, and recorded as put by whichever card
    in play holds it, so no commit and no board reads it as an edit made in place. A card that has the file open gets
    the same bytes in its scratch space, so its own put is not refused for a file that moved under it. With no card
    on its module the file is landed alone, and nothing is recorded against a card that does not exist."""
    rel = os.path.relpath(path, ROOT)
    cid, _ = owner_of(rel, {k: c for k, c in cards().items() if c.get("status") == "doing"})
    with landing():
        land([Arrival(rel, data)])
        if cid:
            book, now = ledger(cid), hashes([rel])[rel]
            if rel in book:
                with open(os.path.join(space(cid), rel), "wb") as f:
                    f.write(data)
            book[rel] = Open(now, now)
            keep(cid, book)

PUT.append(put_file)  # the one way a file written by a command reaches the shared folder [TXN-1]

def cmd_drop(a: Args) -> None:
    """Close open files of a card without putting them. Their copies leave the scratch space and the shared folder
    is not touched: it keeps what the card last put there."""
    held_card(a.card, a.agent)
    book = ledger(a.card)
    for p in [os.path.normpath(p) for p in a.paths]:
        if book.pop(p, None) is None:
            sys.exit("p8: %s is not open on card %s. Nothing was dropped." % (p, a.card))
        if os.path.lexists(os.path.join(space(a.card), p)):
            os.unlink(os.path.join(space(a.card), p))
        print("dropped  %s" % p)
    keep(a.card, book)

def arrivals(card: str, moving: list[str]) -> list[Arrival]:
    """The files a put carries, read from the scratch space. A file deleted there leaves the shared folder."""
    out: list[Arrival] = []
    for p in moving:
        full = os.path.join(space(card), p)
        if os.path.isfile(full):
            with open(full, "rb") as f:
                out.append(Arrival(p, f.read(), 0o755 if os.access(full, os.X_OK) else 0o644))
        else:
            out.append(Arrival(p, None))
    return out

def cmd_put(a: Args) -> None:
    """The transaction: every open file of the card that differs from the shared one goes into the shared folder in
    one step, all or nothing. Each is written whole beside its place and renamed into it, so nobody reads half a
    file. It is refused whole if one file is in a module the card does not solely hold, or if the shared version of
    one changed since it was opened. With one holder that cannot happen, so it is a fault and never a merge."""
    t0 = time.time()
    _, card = held_card(a.card, a.agent)
    book = ledger(a.card)
    with landing():
        mine, shared = hashes(list(book), space(a.card)), hashes(list(book))
        moving = [p for p in book if mine[p] != book[p].base]
        if not moving:
            sys.exit("p8: nothing to put. No open file of %s differs from the shared one. Open one with p8 open." % a.card)
        bad = not_held(a.card, card, moving) + [
            "%s: fault line: the shared file changed since you opened it, and you are its one holder. Somebody edited it in place." % p
            for p in moving if shared[p] != book[p].base]
        if bad:
            refuse(a, bad, "put")
        land(arrivals(a.card, moving))
        keep(a.card, {**book, **{p: Open(mine[p], mine[p] or GONE) for p in moving}})
    secs = time.time() - t0
    event("put", agent=a.agent, card=a.card, files=len(moving), secs=round(secs, 3))
    print("put %d files into the shared folder in one step, in %.2fs:" % (len(moving), secs))
    for p in moving:
        print("  %s%s" % (p, "" if mine[p] else "  (removed)"))
    print('Commit exactly these: p8 commit %s --agent %s -m "..."' % (a.card, a.agent))
