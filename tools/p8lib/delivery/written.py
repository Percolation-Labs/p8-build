"""What the tool itself writes: a file a command changed is a finished file, and is never read as an edit in place."""
from __future__ import annotations

import json, os, sys
from typing import Callable

from p8lib.gitio import P8DIR, ROOT
from p8lib.settings import PUT
from p8lib.delivery.landing import Arrival, hashes, land, landing
from p8lib.delivery.scratch import Open, cards, keep, ledger, space

WRITTEN = os.path.join(P8DIR, "written.json")  # what a command last wrote at each path. It is kept apart from what a
# card has open: a command needs no scratch copy, and it may write a file that no card holds yet, as p8 init does.

def written() -> dict[str, str]:
    """What a command of the tool last put at each path it wrote, by content."""
    if not os.path.exists(WRITTEN):
        return {}
    with open(WRITTEN) as f:
        found: dict[str, str] = json.load(f)
    return found

def by_command(ours: dict[str, str], path: str, now: str | None) -> bool:
    """Whether the shared file is what a command of the tool last wrote there."""
    return now is not None and ours.get(path) == now

def note(found: dict[str, str | None]) -> None:
    """Write down what a command just put in the shared folder, whole or not at all. The folder is held meanwhile."""
    with open(WRITTEN + ".new", "w") as f:
        json.dump({**written(), **found}, f, indent=1, sort_keys=True)
    os.replace(WRITTEN + ".new", WRITTEN)

def open_books(paths: list[str]) -> dict[str, dict[str, Open]]:
    """The ledger of every card in someone's hands that has one of these files open."""
    books = {cid: ledger(cid) for cid, c in cards().items() if c.get("status") == "doing"}
    return {cid: book for cid, book in books.items() if any(p in book for p in paths)}

def refuse_unfinished(card: str, book: dict[str, Open], paths: list[str]) -> None:
    """Stop a command that would write over an edit its holder has not put: the copy in the scratch space is all there is of it."""
    both = [p for p in paths if p in book]
    mine = hashes(both, space(card))
    for p in both:
        if mine[p] != book[p].base:
            sys.exit("p8: nothing was written. The card %s has %s open with an edit that was never put, and this command writes "
                     "the same file. Put it or close it first, with p8 put or p8 open --close." % (card, p))

def put_files(files: dict[str, bytes]) -> None:
    """Put the files a command wrote into the shared folder: all in one step, each whole, and known from then on as
    finished, whoever commits them and whenever. A card that has one open gets the same bytes in its scratch space,
    so its own put is not refused for a file that moved under it."""
    new = {os.path.relpath(os.path.join(os.path.realpath(os.path.dirname(p)), os.path.basename(p)), ROOT): data for p, data in files.items()}
    paths = list(new)
    with landing():
        books = open_books(paths)
        for cid, book in books.items():
            refuse_unfinished(cid, book, paths)
        land([Arrival(p, data) for p, data in new.items()])
        now = hashes(paths)
        note(now)
        for cid, book in books.items():
            for p in [p for p in paths if p in book]:
                with open(os.path.join(space(cid), p), "wb") as f:
                    f.write(new[p])
                book[p] = Open(now[p], now[p])
            keep(cid, book)

def put_file(path: str, data: bytes) -> None:
    """Put one file a command wrote into the shared folder."""
    put_files({path: data})

PUT.append(put_file)  # the one way a file written by a command reaches the shared folder [TXN-1]

def put_change(path: str, change: Callable[[str], str]) -> None:
    """Make one change in a shared file and the same change in every copy a card has open, while the caller holds the
    folder. What was finished stays finished, and what was edited in place stays so. An unfinished edit keeps its own
    lines and takes the change in, so its put is not refused for a file that moved under it. A copy that does not
    read in the middle of its edit is left as it is."""
    was = hashes([path])[path]
    with open(os.path.join(ROOT, path)) as f:
        land([Arrival(path, change(f.read()).encode())])
    now = hashes([path])[path]
    if by_command(written(), path, was):
        note({path: now})
    for cid, book in open_books([path]).items():
        copy = os.path.join(space(cid), path)
        if book[path].base != was or not os.path.isfile(copy):
            continue
        with open(copy) as f:
            text = f.read()
        try:
            text = change(text)
        except ValueError:
            continue
        with open(copy, "w") as f:
            f.write(text)
        keep(cid, {**book, path: Open(now, now if book[path].put else None)})
