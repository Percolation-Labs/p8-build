"""What the fault lines read from the shared folder, read once and kept by the trunk commit and index it was read at.

Whether a file was edited in place, and which folders are projects of their own, are answered by reading the whole
shared folder: git status, the content of every changed file and a list of every file. A board event that moves
neither the folder nor the trunk changes neither answer, so it is given the answer kept from the last read on this
machine at the same trunk commit and index, and reads nothing. The answer is kept in this clone's own folder of the
tool and never on the board, because it is what one folder on one machine holds."""
from __future__ import annotations

import json, os, tempfile
from dataclasses import dataclass

from p8lib.gitio import P8DIR, tip
from p8lib.jurisdiction import changed_paths, nested
from p8lib.delivery.landing import hashes
from p8lib.delivery.written import by_command, written

KEPT = os.path.join(P8DIR, "ground.json")  # the last read of this clone's shared folder, with the trunk commit it was read at
INDEX = os.path.join(os.path.dirname(P8DIR), "index")  # what Git takes as staged: a file added or removed by hand moves it

@dataclass(frozen=True)
class Ground:
    """The shared folder as the fault lines read it. at is the trunk commit and the state of the index it was read at.
    edited is every changed file that no command of the tool wrote, with the name of what it holds, None for a file
    that is gone. nested is the folder of every project nested in this one."""
    at: str
    edited: dict[str, str | None]
    nested: tuple[str, ...]

def kept() -> Ground | None:
    """The last read kept on this machine, or None when there is none or it cannot be read."""
    try:
        with open(KEPT) as f:
            held = json.load(f)
        return Ground(str(held["at"]), dict(held["edited"]), tuple(held["nested"]))
    except (OSError, ValueError, KeyError, TypeError):
        return None  # never read here, or kept by a command stopped halfway: the folder is read

def keep(g: Ground) -> None:
    """Keep a read whole or not at all, so a command stopped halfway leaves the last one or none."""
    os.makedirs(P8DIR, exist_ok=True)
    fd, beside = tempfile.mkstemp(prefix="ground-", dir=P8DIR)
    with os.fdopen(fd, "w") as f:
        json.dump({"at": g.at, "edited": g.edited, "nested": list(g.nested)}, f)
    os.replace(beside, KEPT)

def standing() -> str:
    """Where the trunk and the index stand: HEAD's commit, empty before the first, and when the index last changed."""
    try:
        st = os.stat(INDEX)
        index = "%d-%d" % (st.st_mtime_ns, st.st_size)
    except OSError:
        index = ""
    return "%s %s" % (tip("HEAD") or "", index)

def read() -> Ground:
    """The shared folder read now, and kept for the next event at the same trunk commit and index. Where they stand is
    taken after git status, which may write the index as it reads it."""
    dirty = changed_paths()
    now, ours = hashes(dirty), written()
    g = Ground(standing(), {p: now[p] for p in dirty if not by_command(ours, p, now[p])}, nested())
    keep(g)
    return g

def ground(fresh: bool) -> Ground:
    """The shared folder as the fault lines read it: read now when fresh is asked for or nothing kept here was read at
    the trunk commit and index that stand now, and otherwise the read kept from before."""
    held = None if fresh else kept()
    return held if held is not None and held.at == standing() else read()
