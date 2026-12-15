"""Landing: a set of finished files arrives in the shared folder in one step, each whole or none at all."""
from __future__ import annotations

import fcntl, os, subprocess, sys, time
from contextlib import contextmanager
from dataclasses import dataclass
from typing import Iterator

from p8lib.gitio import OBJECTS, P8DIR, ROOT

@dataclass(frozen=True)
class Arrival:
    """One file on its way into the shared folder. data is what it will hold, or None when the file leaves."""
    path: str
    data: bytes | None
    mode: int = 0o644

@contextmanager
def landing(alone: bool = True) -> Iterator[None]:
    """Hold the folder still. A landing holds it alone, and a reader that wants whole sets holds it with other readers.
    Each lock here is a POSIX record lock, the kind p8b takes with Unix.lockf, so the tool and the core wait for each
    other on one file. Such a lock is the process's: no command holds one of these twice."""
    with open(os.path.join(P8DIR, "landing.lock"), "a+") as lock:
        fcntl.lockf(lock, fcntl.LOCK_EX if alone else fcntl.LOCK_SH)
        yield

@contextmanager
def trunk_still(who: str, what: str) -> Iterator[float]:
    """Hold the trunk still: a commit, until it stands or is taken back, a cut and a follow move it one at a time, so
    what was verified is what stays. It gives the seconds it waited, and says for whom before it waits. Whoever needs
    this lock and the one of landing() takes this one first, so no two commands can wait for each other."""
    t0 = time.time()
    with open(os.path.join(P8DIR, "commit.lock"), "a+") as lock:
        try:
            fcntl.lockf(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:  # held: lockf says so with EAGAIN or EACCES
            lock.seek(0)
            print("p8: waiting for %s. A commit is verified before anything else moves the trunk. Then this %s goes on by itself."
                  % (lock.read() or "the command that moves the trunk now", what), flush=True)
            fcntl.lockf(lock, fcntl.LOCK_EX)
        lock.truncate(0)
        lock.write("the %s of %s" % (what, who))
        lock.flush()
        yield round(time.time() - t0, 3)

def hashes(paths: list[str], root: str = ROOT, filters: bool = False) -> dict[str, str | None]:
    """What each file holds now, as the name Git would give its content. None for a path that is no file."""
    there = [p for p in paths if os.path.isfile(os.path.join(root, p))]
    out: dict[str, str | None] = {p: None for p in paths}
    if there:
        args = ["git", "hash-object", "--stdin-paths"] + ([] if filters else ["--no-filters"])
        r = subprocess.run(args, cwd=root, input="".join(os.path.join(root, p) + "\n" for p in there), capture_output=True, text=True)
        if r.returncode:
            sys.exit("p8: git hash-object failed: " + r.stderr.strip())
        out.update(zip(there, r.stdout.split()))
    return out

def land(arrivals: list[Arrival], root: str = ROOT) -> None:
    """The transaction on the shared folder, while the caller holds landing(): p8b land writes every file whole beside
    its place, then renames each into it, so no reader sees half a file. If any step fails, every file goes back as
    it was and the tool stops."""
    from p8lib.check import BUILD_IT, core_says  # asked here: p8lib.check reads the folder this module lands in
    given = "".join("%s\t%s\t%o\n" % (a.path, "-" if a.data is None else OBJECTS.write("blob", a.data), a.mode) for a in arrivals)
    r = core_says(["land", "--held"], given=given)
    if r is None:
        sys.exit("p8: nothing was put, because no p8b that runs here and lands files came with the tool. " + BUILD_IT)
    if r.returncode:
        sys.exit(r.stderr.strip())
