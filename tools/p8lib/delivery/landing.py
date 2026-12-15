"""Landing: a set of finished files arrives in the shared folder in one step, each whole or none at all."""
from __future__ import annotations

import fcntl, os, subprocess, sys, time
from contextlib import contextmanager
from dataclasses import dataclass
from typing import Iterator

from p8lib.gitio import P8DIR, ROOT, git

NEW, OLD = ".p8-new", ".p8-old"    # a file written beside its place, and the one it replaces, kept until the set is in

LINK = 0o120000                    # the mode Git gives a symbolic link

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

def unseen() -> None:
    """Git never reports the files a landing writes beside their places, so no commit and no board ever sees one."""
    path = git("rev-parse", "--git-path", "info/exclude").stdout.strip()
    path = path if os.path.isabs(path) else os.path.join(ROOT, path)
    have = open(path).read() if os.path.exists(path) else ""
    if "*" + NEW not in have:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a") as f:
            f.write("*%s\n*%s\n" % (NEW, OLD))

def beside(root: str, a: Arrival) -> None:
    """Write one arriving file whole, beside the place it will take."""
    full = os.path.join(root, a.path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    if os.path.lexists(full + NEW):
        os.unlink(full + NEW)
    if a.data is not None and a.mode == LINK:
        os.symlink(a.data.decode(), full + NEW)
    elif a.data is not None:
        with open(full + NEW, "wb") as f:
            f.write(a.data)
        os.chmod(full + NEW, a.mode)

def swap(root: str, a: Arrival) -> None:
    """Put one file in its place by a rename, keeping what was there beside it until the whole set is in."""
    full = os.path.join(root, a.path)
    if os.path.lexists(full) and a.data is None:
        os.rename(full, full + OLD)
    elif os.path.lexists(full):
        os.link(full, full + OLD, follow_symlinks=False)
    if a.data is not None:
        os.replace(full + NEW, full)

def undo(root: str, done: list[Arrival]) -> None:
    """Give every file that was already swapped its old content back, or take it away if it was new."""
    for a in reversed(done):
        full = os.path.join(root, a.path)
        if os.path.lexists(full + OLD):
            os.replace(full + OLD, full)
        elif os.path.lexists(full):
            os.unlink(full)

def land(arrivals: list[Arrival], root: str = ROOT) -> None:
    """The transaction on the shared folder. Every file is first written whole beside its place, then each takes its
    place by a rename, so no reader sees half a file. If any step fails, every file goes back as it was and the tool stops."""
    unseen()
    done: list[Arrival] = []
    try:
        for a in arrivals:
            beside(root, a)
        for a in arrivals:
            done.append(a)
            swap(root, a)
    except OSError as e:
        undo(root, done)
        sys.exit("p8: nothing was put. The shared folder is as it was: %s" % e)
    finally:
        for a in arrivals:
            for left in (os.path.join(root, a.path) + NEW, os.path.join(root, a.path) + OLD):
                if os.path.lexists(left):
                    os.unlink(left)
