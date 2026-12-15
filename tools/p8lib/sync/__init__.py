"""The same record on every device: p8b sync fetches origin's board, replays what only this device has and pushes."""
from __future__ import annotations

import os, sys, time
from typing import NoReturn

from p8lib.gitio import Args, ENTRY, REMOTE, git, origin_configured, tip
from p8lib.check import core_says, installed_answers

# Where this device keeps what origin's signal channel held when it last looked. The channel is the branch p8-now.
SIGNAL_REMOTE = "refs/remotes/origin/p8-now"

# The board and the signal, each as a pattern that matches its one branch, so one fetch brings in both whichever exist.
CHANNELS = ("+refs/heads/p8-board*:" + REMOTE + "*", "+refs/heads/p8-now*:" + SIGNAL_REMOTE + "*")

FETCHED: list[bool] = []  # origin was fetched in this command, so p8b sync is told and reads it once
FAILED: list[str] = []    # why a sync of this command could not bring the board in step: the next one is not tried

def has_origin() -> bool:
    """Whether there is an origin to share with, and the tool is not told to stay offline."""
    if os.environ.get("P8_OFFLINE"):
        return False
    return bool(origin_configured()) or git("remote", "get-url", "origin", check=False).returncode == 0

def local_only() -> list[str]:
    """The events this clone's board holds that origin's board does not, oldest first, by their subjects."""
    mine, theirs = tip(), tip(REMOTE)
    if not mine:
        return []
    span = "%s..%s" % (theirs, mine) if theirs else mine
    return git("log", "--reverse", "--format=%s", span, check=False).stdout.splitlines()

def stranded(why: str) -> NoReturn:
    """Stop the command: what it wrote did not reach origin, so it is not done. Its events stay on this clone's board,
    and the next command that reaches origin delivers them first."""
    FAILED[:] = [why]
    left = local_only()
    held = ("Only this clone's board holds: %s. They are not on origin, so they are not done; the next p8 command that "
            "reaches origin delivers them first (p8 sync)." % "; ".join(left)) if left else "Nothing was written."
    sys.exit("p8: %s. %s" % (why, held))

LOCK_LOST = ("cannot lock ref", ".lock': File exists")  # another Git of this clone holds a ref a moment: asked again

def fetch_signal() -> None:
    """Bring in origin's signal channel, so a flash made on another device is seen here, in the one fetch of the
    command, the board's with it. Nothing local is changed. An origin that cannot be reached is not asked again by this
    command, and the sync that follows stops it."""
    if not has_origin() or FETCHED or FAILED:
        return
    for n in range(10):
        r = git("fetch", "-q", "--prune", "origin", *CHANNELS, check=False)
        if not (r.returncode and any(w in r.stderr for w in LOCK_LOST)):
            break
        time.sleep(0.05 * (n + 1))
    FETCHED.append(True)
    if r.returncode:
        FAILED[:] = ["origin could not be reached, so the board was not read and nothing can be decided on it: "
                     + (r.stderr.strip().splitlines() or ["git gave no reason"])[-1] + ". To work on this clone's board alone, set P8_OFFLINE=1"]

def sync() -> list[str]:
    """Bring in the board and the signal from origin, replay what only this device has on top of the board, and push,
    all by p8b sync. Returns the events dropped. A sync that could not bring the board in step stops the command, and so
    does every later one of the same command, without asking origin again."""
    if not has_origin():
        return []
    if FAILED:
        stranded(FAILED[0])
    r = core_says(["sync", "--tool", ENTRY] + ["--fetched"] * bool(FETCHED))
    if r is None:
        installed_answers(sys.argv[1:])  # no p8b here syncs: the installed release does the whole command
    FETCHED.append(True)
    if r.returncode:
        stranded(r.stderr.strip().removeprefix("p8b: ") or "p8b sync gave no reason")
    return r.stdout.splitlines()

def delivered() -> None:
    """Sync after a write, and stop the command unless origin holds every event it wrote: an event dropped because its
    card changed on origin first is not done, and the command says so instead of reporting success."""
    dropped = sync()
    if dropped:
        sys.exit("p8: dropped, the card had changed on origin first, so origin does not hold: %s. That was not done." % "; ".join(dropped))

def cmd_sync(a: Args) -> None:
    """Bring the board in step with origin and say which messages were dropped."""
    dropped = sync()
    for d in dropped:
        print("dropped, the card had changed on origin: " + d)
    print("board is in step with origin" if has_origin() else "no origin, the board is local only")
    if dropped:
        sys.exit(1)
