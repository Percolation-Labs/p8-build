"""Finished files: what a commit takes from the shared folder, what a take-back leaves, and who edited in place."""
from __future__ import annotations

import os, shlex, shutil, sys

from p8lib.gitio import Args, ROOT, ZERO, git
from p8lib.record import Card, event
from p8lib.jurisdiction import module_of_path, owner_of
from p8lib.delivery.landing import hashes
from p8lib.delivery.scratch import GONE, Open, in_place, keep, ledger, space
from p8lib.delivery.written import by_command, written

def was_put(book: dict[str, Open], path: str, now: str | None) -> bool:
    """Whether the shared file is what its holder's card last put there."""
    return path in book and book[path].put == (now or GONE)

def put_only(card: str, agent: str, paths: list[str]) -> list[str]:
    """The files a commit takes: the ones the card put and the ones a command of the tool wrote. Any other changed file that was never put was edited in place. It
    is named, and edit.in_place decides: flag lets its holder's commit take it this time, refuse stops the commit."""
    book, now, ours = ledger(card), hashes(paths), written()
    loose = [p for p in paths if not was_put(book, p, now[p]) and not by_command(ours, p, now[p])]
    if loose:
        stop = in_place() == "refuse"
        for p in loose:
            print("%s: edited in place in the shared folder, never put%s" % (p, ", not committed" if stop else ""))
        event("in_place", agent=agent, card=card, paths=loose)
        print("p8: the shared folder holds finished files only. Open a file with p8 open %s <path>, edit the copy and p8 put it." % card)
        if not stop:
            print("p8: this is a warning and the commit goes ahead with these files, because edit.in_place is flag. "
                  "When the project sets it to refuse, a commit takes only files that were put.")
        if stop:
            print("p8: nothing was committed, because edit.in_place is refuse. p8 open takes each of these as it stands.")
            sys.exit(4)
    return paths

def closed(card: str, agent: str, paths: list[str]) -> None:
    """A commit ends the transaction of each file it took: the file is closed, its copy leaves the scratch space and
    its file lease goes back. A copy that was edited again after the put stays open and leased. The card may go on, so the line that opens them again is printed."""
    book = ledger(card)
    mine = hashes(list(book), space(card))
    shut: list[str] = []
    for p in [p for p in paths if p in book]:
        if mine[p] == book[p].base:
            del book[p]
            if mine[p]:
                os.unlink(os.path.join(space(card), p))
                shut.append(p)
        else:
            book[p] = Open(book[p].base, None)
    keep(card, book)
    from p8lib.claim.asking import release  # asked here, not at the top: p8lib.claim imports this module
    release(Args(card=card, agent=agent), [p for p in paths if p not in book], "committed")
    if shut:
        print("closed %d files. To go on with them: p8 open %s %s --agent %s" % (len(shut), card, shlex.join(shut), agent))

def returned(card: str, paths: list[str], before: str) -> None:
    """What a commit that was taken back leaves: nothing staged in the shared folder, and every file of the commit
    open in the card's scratch space, where it is fixed and put again."""
    if before == ZERO:
        git("rm", "-q", "--cached", "--ignore-unmatch", "--", *paths, check=False)
    else:
        git("reset", "-q", before, "--", *paths, check=False)
    book, now = ledger(card), hashes(paths)
    for p in [p for p in paths if p not in book]:
        book[p] = Open(now[p], None)
        if now[p]:
            os.makedirs(os.path.dirname(os.path.join(space(card), p)), exist_ok=True)
            shutil.copy2(os.path.join(ROOT, p), os.path.join(space(card), p))
    keep(card, book)
    print("p8: nothing is left staged in the shared folder. The files of the commit are open in your scratch space: %s" % space(card))

def in_place_lines(cards: dict[str, Card], edited: dict[str, str | None]) -> list[str]:
    """One fault line for each module with files that differ from the last commit and were not put by their holder:
    somebody edited them in place, so the shared folder may hold a file in the middle of an edit. edited is every
    changed file no command of the tool wrote, with what it holds, as the shared folder was last read."""
    doing = {k: c for k, c in cards.items() if c.get("status") == "doing"}
    found: dict[tuple[str, str], list[str]] = {}
    for p, now in edited.items():
        cid, holder = owner_of(p, doing)
        if not (cid and was_put(ledger(cid), p, now)):
            who = "Its holder %s opens them as they stand: p8 open %s <path>." % (holder, cid) if cid else "Nobody holds it."
            found.setdefault((module_of_path(p) or "none", who), []).append(p)
    return ["fault line: %d files of the module %s were edited in place in the shared folder and never put: %s%s. %s" % (
        len(ps), m, ", ".join(ps[:3]), " and %d more" % (len(ps) - 3) if len(ps) > 3 else "", who) for (m, who), ps in sorted(found.items())]
