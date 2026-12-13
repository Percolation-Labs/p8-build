"""The same record on every device: fetch, replay what only this device has, push."""
from __future__ import annotations

import os

from p8lib.gitio import Args, BOARD, REMOTE, ZERO, Done, blob_at, git, is_ancestor, line_from, new_commit, origin_configured, tip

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

def fetched(again: bool = False) -> Done:
    """Origin's board and signal, brought in once for the whole command, or again when origin is known to have moved."""
    if again or not FETCHED:
        FETCHED[:] = [git("fetch", "-q", "--prune", "origin", *CHANNELS, check=False)]
    return FETCHED[0]

def fetch_signal() -> None:
    """Bring in origin's signal channel, so a flash made on another device is seen here. Nothing local is changed."""
    if has_origin():
        fetched()

def unmoved_files(commit: str, onto: str) -> dict[str, str] | None:
    """The files one board event changes, or None if any of them is no longer what the event started from."""
    files: dict[str, str] = {}
    lost = False
    for line in git("diff-tree", "-r", "--no-commit-id", "--root", commit).stdout.splitlines():
        meta, path = line.split("\t")
        if path.count("/") == 1 and path.endswith("/state.json"):  # <project>/state.json follows the board: the next event
            continue                                               # writes it again, so it is never a conflict and never carried
        before, after = meta.split()[2], meta.split()[3]
        if (blob_at(onto, path) or ZERO) != before:
            lost = True
        files[path] = after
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

def push_board(mine: str) -> bool:
    """Push the board. False only when origin moved first, so the caller fetches again."""
    p = git("push", "-q", "origin", BOARD + ":" + BOARD, check=False)
    if p.returncode == 0:
        if tip(REMOTE) != mine:  # Git moves it itself where origin's branches are fetched to refs/remotes/origin
            git("update-ref", REMOTE, mine)
        return True
    if "rejected" not in p.stderr and "fetch first" not in p.stderr:
        print("p8: could not push the board: " + (p.stderr.strip().splitlines() or ["unknown error"])[-1])
        return True
    return False

def sync() -> list[str]:
    """Bring in the board and the signal from origin, replay what only this device has on top of the board, and push. Returns dropped events."""
    if not has_origin():
        return []
    dropped: list[str] = []
    refused = False
    for _ in range(5):
        if fetched(again=refused).returncode:
            print("p8: could not reach origin, working on the local board")
            return dropped
        theirs, mine = tip(REMOTE), tip()
        refused = False
        if theirs and mine != theirs and not take_in(mine, theirs, dropped):
            continue
        mine = tip()
        if not mine or mine == tip(REMOTE) or push_board(mine):
            return dropped
        refused = True
    print("p8: the board on origin kept moving, try p8 sync again")
    return dropped

def cmd_sync(a: Args) -> None:
    """Bring the board in step with origin and say which messages were dropped."""
    dropped = sync()
    for d in dropped:
        print("dropped, the card had changed on origin: " + d)
    print("board is in step with origin" if has_origin() else "no origin, the board is local only")
