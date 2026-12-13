"""The same record on every device: fetch, replay what only this device has, push."""
from __future__ import annotations

import os, random, sys, time
from typing import NoReturn

from p8lib.gitio import P8DIR, Args, BOARD, REMOTE, ZERO, Done, blob_at, git, is_ancestor, line_from, new_commit, origin_configured, tip

# Where this device keeps what origin's signal channel held when it last looked. The channel is the branch p8-now.
SIGNAL_REMOTE = "refs/remotes/origin/p8-now"

# The board and the signal, each as a pattern that matches its one branch: a pattern that matches nothing on origin is
# no error, so one fetch brings in both whichever exist, and with --prune one that is gone from origin is gone here.
CHANNELS = ("+refs/heads/p8-board*:" + REMOTE + "*", "+refs/heads/p8-now*:" + SIGNAL_REMOTE + "*")

# What origin answered the one fetch of this command. A sync after it fetches again only when its push was refused,
# since that alone says origin moved, so one command reads origin once.
FETCHED: list[Done] = []

def has_origin() -> bool:
    """Whether there is an origin to share with, and the tool is not told to stay offline."""
    if os.environ.get("P8_OFFLINE"):
        return False
    return bool(origin_configured()) or git("remote", "get-url", "origin", check=False).returncode == 0

PATIENCE = 30  # seconds a write may keep finding origin's board moved before the command stops

LOCK_LOST = ("cannot lock ref", ".lock': File exists")  # another Git of this clone holds a ref a moment: asked again

def fetched(again: bool = False) -> Done:
    """Origin's board and signal, brought in once for the whole command, or again when origin is known to have moved. A
    lock another Git of this clone holds for an instant is waited out, as the core waits it out."""
    if again or not FETCHED:
        for n in range(10):
            FETCHED[:] = [git("fetch", "-q", "--prune", "origin", *CHANNELS, check=False)]
            if not (FETCHED[0].returncode and any(w in FETCHED[0].stderr for w in LOCK_LOST)):
                break
            time.sleep(0.05 * (n + 1))
    return FETCHED[0]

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
    left = local_only()
    held = ("Only this clone's board holds: %s. They are not on origin, so they are not done; the next p8 command that "
            "reaches origin delivers them first (p8 sync)." % "; ".join(left)) if left else "Nothing was written."
    sys.exit("p8: %s. %s" % (why, held))

def fetch_signal() -> None:
    """Bring in origin's signal channel, so a flash made on another device is seen here. Nothing local is changed."""
    if has_origin():
        fetched()

def unmoved_files(commit: str, onto: str) -> dict[str, str | None] | None:
    """The files one board event changes, each with its new blob or None where the event took it away (a lease given
    back), or None for the whole event if any of them is no longer what the event started from."""
    files: dict[str, str | None] = {}
    lost = False
    for line in git("diff-tree", "-r", "--no-commit-id", "--root", commit).stdout.splitlines():
        meta, path = line.split("\t")
        if path.count("/") == 1 and path.endswith("/state.json"):  # <project>/state.json follows the board: the next event
            continue                                               # writes it again, so it is never a conflict and never carried
        before, after = meta.split()[2], meta.split()[3]
        if (blob_at(onto, path) or ZERO) != before:
            lost = True
        files[path] = None if set(after) == {"0"} else after  # Git's diff names a file taken away by a hash of zeros
    return None if lost else files

def replay(mine: str, theirs: str, dropped: list[str]) -> str:
    """Both sides moved. Replay my events on theirs. An event loses if its card changed over there."""
    base = git("merge-base", mine, theirs, check=False).stdout.strip()
    new = theirs
    for c in git("rev-list", "--reverse", ("%s..%s" % (base, mine)) if base else mine).stdout.split():
        msg = git("log", "-1", "--format=%B", c).stdout
        who, when = git("log", "-1", "--format=%an|%at", c).stdout.strip().split("|")
        files = unmoved_files(c, new)
        if files is None:
            dropped.append(msg.splitlines()[0])
            continue
        new = new_commit(new, files, msg, who=who, when=int(when))
    return new

def take_in(mine: str | None, theirs: str, dropped: list[str]) -> bool:
    """Make the local board hold what origin has. False if the board moved meanwhile, so the caller starts again."""
    if mine and line_from(theirs, mine) is not None:  # only this device moved, as after its own event: read, not asked
        return True
    if not mine or is_ancestor(mine, theirs):
        return git("update-ref", BOARD, theirs, mine or ZERO, check=False).returncode == 0
    if is_ancestor(theirs, mine):
        return True
    return git("update-ref", BOARD, replay(mine, theirs, dropped), mine, check=False).returncode == 0

MOVED = ("fetch first", "non-fast-forward", "stale info", "cannot lock ref")  # origin's board moved first, or is moving now

def whole(mine: str) -> None:
    """Stop before a push unless every object the board built here names can be read, so a bad tree never leaves the
    machine. Only what origin's board lacks is walked."""
    theirs = tip(REMOTE)
    r = git("rev-list", "--objects", "--missing=error", mine, *(["--not", theirs] if theirs else []), check=False)
    if r.returncode:
        sys.exit("p8: the board this clone built is not whole, so nothing was pushed: %s"
                 % (r.stderr.strip().splitlines() or ["git gave no reason"])[-1])

def push_board(mine: str) -> bool:
    """Push the board, once it is whole. True only once origin's board holds it; False when origin moved first, so
    the caller fetches again. Any other refusal stops the command, saying what is left on this clone's board alone."""
    whole(mine)
    p = git("push", "-q", "origin", BOARD + ":" + BOARD, check=False)
    if p.returncode == 0:
        if tip(REMOTE) != mine:  # Git moves it itself where origin's branches are fetched to refs/remotes/origin
            git("update-ref", REMOTE, mine)
        return True
    if not any(w in p.stderr for w in MOVED):  # a hook that declined, a full disk, a dead link: origin does not hold it
        stranded("origin did not take the board's push: " + (p.stderr.strip().splitlines() or ["git gave no reason"])[-1])
    return False

def tally(rounds: int) -> None:
    """Keep how many rounds of fetch and push one write of the board took, one line each in this clone's Git folder,
    so a run of many agents can say how much they fought over the board."""
    with open(os.path.join(P8DIR, "board-rounds"), "a") as f:
        f.write("%d\n" % rounds)

def read_origin(refused: bool, rounds: int) -> None:
    """Fetch origin for one round, after a wait that grows at random when origin moved first, so agents that collided
    spread out. A board that cannot be read stops the command: nothing is decided on a board that may be stale."""
    if refused:
        time.sleep(random.uniform(0.0, 0.05 * min(rounds, 10)))
    if fetched(again=refused).returncode:
        stranded("origin could not be reached, so the board was not read and nothing can be decided on it: "
                 + (FETCHED[0].stderr.strip().splitlines() or ["git gave no reason"])[-1] + ". To work on this clone's board alone, set P8_OFFLINE=1")

def sync() -> list[str]:
    """Bring in the board and the signal from origin, replay what only this device has on top of the board, and push.
    Returns dropped events. A push origin refuses because it moved first is tried again after a jittered wait that
    grows, for up to PATIENCE seconds, so agents that collide do not collide again in step; past that the command stops."""
    if not has_origin():
        return []
    dropped: list[str] = []
    refused, rounds, until = False, 0, time.time() + PATIENCE
    while rounds == 0 or time.time() < until:
        rounds += 1
        read_origin(refused, rounds)
        theirs, mine = tip(REMOTE), tip()
        refused = False
        if theirs and mine != theirs and not take_in(mine, theirs, dropped):
            continue
        mine = tip()
        if not mine or mine == tip(REMOTE):
            return dropped
        if push_board(mine):
            tally(rounds)
            return dropped
        refused = True
    stranded("the board on origin kept moving through %d rounds of fetch and push in %d seconds" % (rounds, PATIENCE))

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
