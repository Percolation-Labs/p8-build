"""The scratch space of a card: where its files are edited, and the one step that puts them in the shared folder."""
from __future__ import annotations

import json, os, shutil, subprocess, sys, time
from dataclasses import asdict, dataclass

from p8lib.gitio import P8DIR, PREFIX, PROJECT, ROOT, Args, git, tip
from p8lib.record import Card, event, held_card
from p8lib.check import over_the_caps
from p8lib.jurisdiction import changed_paths, derived_of, in_box, module_of_path, owner_of
from p8lib.delivery.clearing import clear_all, say_never_opened, set_aside
from p8lib.delivery.landing import Arrival, hashes, land, landing
from p8lib.delivery.contracts import contracts_changed
from p8lib.delivery.readable import refuse_unreadable
from p8lib.delivery.stale import from_the_trunk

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
    stand in the way of another agent. A file the trunk does not hold is moved aside and named, never deleted."""
    book = ledger(card)
    clear_all(space(card), {p: o.base for p, o in book.items()})
    if os.path.exists(space(card) + ".json"):
        os.unlink(space(card) + ".json")
    return sorted(book)

def copy_in(card: str, path: str) -> None:
    """Copy a shared file to its place in a card's scratch space. A file already there was written by hand before it
    was opened: it is the agent's work, so it stays, and that is said."""
    there, shared = os.path.join(space(card), path), os.path.join(ROOT, path)
    if os.path.lexists(there):
        print("%s: you wrote this file before you opened it, so yours is kept and the shared one was not copied over it. "
              "A put replaces the shared one with yours: compare it with %s first." % (path, shared))
        return
    os.makedirs(os.path.dirname(there), exist_ok=True)
    shutil.copy2(shared, there)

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

def not_held(cid: str, card: Card, paths: list[str]) -> list[str]:
    """One line for each file this card may not write: in no module, or in a module outside its surface. Who holds a
    file is not judged here: that is the one decision of the lease, which p8 open asks before it copies anything."""
    out: list[str] = []
    for p in paths:
        if module_of_path(p) is None:
            out.append("%s: in no module, so no card can hold it" % p)
        elif not in_box(p, card):
            out.append("%s: in the module %s, which your card does not hold" % (p, module_of_path(p)))
    return out

def wanted(card: Card, paths: list[str]) -> list[str]:
    """The modules these files are in that the card does not hold, in the order of the files. A file in no module is
    not one of them: no card can hold it. A card with pattern boxes grows by no module, so it wants none."""
    if "surface" not in card:
        return []
    found = (module_of_path(p) for p in paths)
    return list(dict.fromkeys(m for m in found if m is not None and m not in card["surface"]))

def widened(card: Card, modules: list[str]) -> Card:
    """The card as it would stand with these modules in its surface."""
    return {**card, "surface": card["surface"] + modules} if modules else card

def say_wanted(card: Card, paths: list[str]) -> None:
    """For each opened file in a module the card does not hold, that the put will ask for that module, and who holds
    it now. Opening only copies; the one decision about a module is the lease's, asked by p8 put."""
    doing = {k: c for k, c in cards().items() if c.get("status") == "doing"}
    for p in paths:
        if module_of_path(p) in wanted(card, [p]):
            other, holder = owner_of(p, doing)
            now = "held now by %s on card %s" % (holder, other) if other else "held by no card now"
            print("%s: in the module %s, which your card does not hold yet (%s). p8 put asks the lease for it." % (p, module_of_path(p), now))

def ask_lease(a: Args, card: Card, book: dict[str, Open]) -> Card:
    """Before a put, ask for every module the card lacks that a changed file is in, one p8 claim --module each, through the
    one decision claim and extend go through: granted when no card in hand holds it, taken over at once when its
    holder's lease ran out, refused with when it runs out otherwise. A refusal ends the put with status 3, nothing put.
    The card as it stands after the asks is answered."""
    outside = [p for p in book if module_of_path(p) in wanted(card, [p])]
    mine = hashes(outside, space(a.card)) if outside else {}
    changed = [p for p in outside if mine[p] != book[p].base]
    from p8lib.claim import extend  # asked here, not at the top: p8lib.claim imports this module for release
    for m in wanted(card, changed):
        files = ", ".join(p for p in changed if module_of_path(p) == m)
        try:
            extend(Args(card=a.card, agent=a.agent, module=m, why="p8 put writes %s" % files))
        except SystemExit:
            print("p8: nothing was put. The put needed the module %s for %s." % (m, files))
            raise
    return held_card(a.card, a.agent)[1] if changed else card

def ask_contracts(a: Args, book: dict[str, Open]) -> None:
    """Before a put, ask for the contract lease of each module whose contract a changed file changes: an .mli diff, a
    public name changed or removed, or the module's schematic entry. A refusal names the contract holder and ends the
    put with status 3, nothing put. A change behind the contract needs only its file leases."""
    from p8lib.claim.asking import lease
    mods = contracts_changed({p: book[p].base for p in book}, space(a.card))
    if mods:
        print("this put changes the contract of %s, so it asks for the contract lease." % ", ".join(mods))
        lease(a, [], mods)

def ask_files(a: Args, book: dict[str, Open]) -> None:
    """Before a put, ask for the file lease of each changed file the card has no lease on: a copy opened by a p8 from
    before leases were per file has none, and another card may have opened the file since. A refusal names the holder
    and ends the put with status 3, nothing put."""
    from p8lib.claim.asking import lease, who
    mine = hashes(list(book), space(a.card))
    held = who([p for p in book if mine[p] != book[p].base and not derived_of(p)])
    lease(a, [p for p, f in held.items() if f.get("card") != a.card])

def refuse(a: Args, lines: list[str], what: str) -> None:
    """Say why nothing was done, record it and end with status 4."""
    for line in lines:
        print(line)
    event("put_refused", agent=a.agent, card=a.card, why=lines)
    print("p8: nothing was %s. Only the holder of a file's module writes it. Ask for what you need in it: "
          'p8 need <path> --agent %s --why "..."' % (what, a.agent))
    sys.exit(4)

def leased_for_open(a: Args, paths: list[str]) -> str:
    """Ask the lease for each file an open takes, but a derived one, which nobody holds since a landing rebuilds it
    from its sources. What the grant said, and a line for each derived file, for the open to print after its copies."""
    from p8lib.claim.asking import lease  # asked here, not at the top: p8lib.claim imports this module for release
    rebuilt = [p for p in paths if derived_of(p)]
    granted = lease(a, [p for p in paths if p not in rebuilt], later=True)
    return granted + "".join("%s: derived, so nobody holds it; a landing rebuilds it with: %s\n" % (p, derived_of(p)) for p in rebuilt)

def joined(paths: list[str]) -> list[str]:
    """A line for each path that is no file while words of it are: several paths given as one word, as a shell that
    does not split a variable gives them."""
    there = lambda p: os.path.isfile(os.path.join(ROOT, p))
    words = {p: [w for w in p.split() if there(w)] for p in paths if len(p.split()) > 1 and not os.path.exists(os.path.join(ROOT, p))}
    return ["p8: %r is no file, and these words of it are: %s. Give each path as a word of its own." % (p, ", ".join(ws)) for p, ws in words.items() if ws]

def cmd_open(a: Args) -> None:
    """Open files of a card's modules for editing in the card's scratch space. Each is copied there from the shared
    folder as it stands, at the same path, once the clone has followed the trunk on origin wherever it changed one, and a path that does not exist yet is marked as a new file. Nothing in
    the shared folder changes. It is refused whole if one path is in no module or in a module of the card's surface
    that another card took first. A file in a module the card does not hold yet is opened too, and it is said that
    p8 put asks the lease for that module: opening only copies, and the one decision about a module is the lease's.
    To remove a file, open it and delete the copy. A file written by hand where the copy would go is kept as it is."""
    _, card = held_card(a.card, a.agent)
    paths = list(dict.fromkeys(os.path.normpath(p) for p in a.paths))
    if joined(paths):
        sys.exit("\n".join(joined(paths)))
    bad = not_held(a.card, widened(card, wanted(card, paths)), paths)
    if bad:
        refuse(a, bad, "opened")
    say_wanted(card, paths)
    book = ledger(a.card)
    asked = [p for p in paths if p not in book]
    granted = leased_for_open(a, asked)  # the one decision; a refusal ends it with status 3, nothing copied
    from_the_trunk(a, asked, [p for p in asked if not derived_of(p)])  # copied from what the trunk on origin holds now
    found, loose = hashes(paths), set(changed_paths())
    for p in paths:
        there = os.path.join(space(a.card), p)
        if p in book:
            print("already open  %s" % there)
            continue
        os.makedirs(os.path.dirname(there), exist_ok=True)
        if found[p]:
            copy_in(a.card, p)
        # A file its holder opens as it stands in the shared folder is the holder's finished file from then on.
        book[p] = Open(found[p], found[p] if p in loose else None)
        print("%s  %s" % ("opened" if found[p] else "new   ", there))
    keep(a.card, book)
    sys.stdout.write(granted)
    print("Edit there. Run it over everyone's finished files: p8 try %s --agent %s -- <command>" % (a.card, a.agent))
    print("Put it in the shared folder in one step: p8 put %s --agent %s" % (a.card, a.agent))

def trunk_version(path: str) -> Arrival:
    """A file as the last commit of the trunk holds it, or its removal when the trunk has none.
    Git reads a path after a colon from the top of the repository, which is not always where the project lies."""
    r = subprocess.run(["git", "cat-file", "-p", "HEAD:" + PREFIX + path], cwd=ROOT, capture_output=True)
    mode = git("ls-tree", "HEAD", "--", path, check=False).stdout.split(" ")[0]
    return Arrival(path, r.stdout if r.returncode == 0 else None, 0o755 if mode == "100755" else 0o644)

def cmd_drop(a: Args) -> None:
    """Close open files of a card without putting them, and give their leases back. A file the card put and did not
    commit goes back in the shared folder to the trunk's version, so no one's commit takes what nobody holds; the
    card's own copy is kept in <card>.dropped beside its scratch space."""
    held_card(a.card, a.agent)
    book, paths = ledger(a.card), [os.path.normpath(p) for p in a.paths]
    missing = [p for p in paths if p not in book]
    if missing:
        sys.exit("p8: %s is not open on card %s. Nothing was dropped." % (missing[0], a.card))
    undone = [p for p in paths if book[p].put is not None]
    if undone:
        with landing():
            land([trunk_version(p) for p in undone])
    for p in paths:
        book.pop(p)
        aside = set_aside(space(a.card), p)
        print("dropped  %s%s%s" % (p, ", the trunk's version is back in the shared folder" if p in undone else "",
                                   ", your copy kept at %s" % aside if aside else ""))
    keep(a.card, book)
    from p8lib.claim.asking import release as give_back
    give_back(a, paths, "dropped")

def arrivals(card: str, moving: list[str]) -> list[Arrival]:
    """The files a put carries, read from the scratch space. A file deleted there leaves the shared folder."""
    out: list[Arrival] = []
    for p in moving:
        full = os.path.join(space(card), p)
        if os.path.isfile(full):
            with open(full, "rb") as f:
                out.append(Arrival(p, f.read(), 0o755 if os.stat(full).st_mode & 0o100 else 0o644))
        else:
            out.append(Arrival(p, None))
    return out

def refuse_over(a: Args, over: list[str]) -> None:
    """Stop a put of files that p8 commit would refuse for the caps, while nobody else has seen them."""
    if not over:
        return
    print("\n".join(over))
    event("put_refused", agent=a.agent, card=a.card, why=over)
    print("p8: nothing was put, because p8 commit would refuse these. Fix the copies in %s and put them again. A branch is an if, a loop, "
             "a try, a with, an and or an or, and a comprehension counts as one." % space(a.card))
    sys.exit(4)

def cmd_put(a: Args) -> None:
    """The transaction: every open file of the card that differs from the shared one goes into the shared folder in
    one step, all or nothing. Each is written whole beside its place and renamed into it, so nobody reads half a
    file. First it asks, through the one lease decision of claim and extend, for each module a changed file is in
    that the card does not hold yet; a refusal ends it with status 3 and says when the holder's lease runs out. It is
    refused whole if one file is in a module the card does not solely hold, or if the shared version of one changed
    since it was opened, or if a file is over a cap of the quality settings. With one holder that cannot happen, so it
    is a fault and never a merge. A file of the scratch space that was never opened is named, with the line that opens it."""
    t0 = time.time()
    _, card = held_card(a.card, a.agent)
    book = ledger(a.card)
    card = ask_lease(a, card, book)
    ask_files(a, book)
    ask_contracts(a, book)
    with landing():
        mine, shared = hashes(list(book), space(a.card)), hashes(list(book))
        moving = [p for p in book if mine[p] != book[p].base]
        if not moving:
            say_never_opened(a.card, a.agent, space(a.card), list(book))
            sys.exit("p8: nothing to put. No open file of %s differs from the shared one. Open one with p8 open." % a.card)
        bad = not_held(a.card, card, moving) + [
            "%s: fault line: the shared file changed since you opened it, and you are its one holder. Somebody edited it in place." % p
            for p in moving if shared[p] != book[p].base]
        if bad:
            refuse(a, bad, "put")
        refuse_over(a, over_the_caps([p for p in moving if mine[p]], space(a.card)))
        refuse_unreadable(a, space(a.card), moving)
        land(arrivals(a.card, moving))
        keep(a.card, {**book, **{p: Open(mine[p], mine[p] or GONE) for p in moving}})
    secs = time.time() - t0
    event("put", agent=a.agent, card=a.card, files=len(moving), secs=round(secs, 3))
    print("put %d files into the shared folder in one step, in %.2fs:" % (len(moving), secs))
    for p in moving:
        print("  %s%s" % (p, "" if mine[p] else "  (removed)"))
    say_never_opened(a.card, a.agent, space(a.card), list(book))
    print('Commit exactly these: p8 commit %s --agent %s -m "..."' % (a.card, a.agent))
