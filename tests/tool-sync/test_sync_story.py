# covers: tool-sync, tool-gitio
"""Story of the sync module: one board shared through origin."""
import socket, subprocess, sys

import pytest
from story_kit import ENV, P8, designed, git, p8


def test_two_devices_share_one_board(tmp_path):
    """STORY-3: two clones see the same board through origin, and a card claimed on both goes to one of them.
    With SYNC-3, a command whose write origin does not take (a dead connection, a hook that declines) gives origin up once, exits non-zero naming
    the events only this clone's board holds, and the next command that reaches origin delivers them.
    With SYNC-2, a command fetches origin once, and its push of the board runs no push hook of p8's and no maintenance, while the guard still holds main."""
    a, origin, b = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "sync")
    git(str(tmp_path), "clone", "-q", origin, b)
    assert "open" in p8(b, "status", "--cards")  # a fresh clone reads the board with no setup
    offline = dict(ENV, P8_OFFLINE="1")
    for where, who in ((a, "Ada"), (b, "Bram")):  # both claim the same card before either has synced
        r = subprocess.run([sys.executable, P8, "claim", "store", "--agent", who], cwd=where, env=offline, capture_output=True, text=True)
        assert r.returncode == 0, r.stdout + r.stderr
    p8(a, "sync")
    assert "dropped" in p8(b, "sync", ok=False)  # the second claim to reach origin loses, is told so, and the sync fails
    board = p8(b, "status", "--cards")
    assert "Ada" in board and "Bram" not in board
    assert "occupied by Ada" in p8(b, "claim", "store", "--agent", "Bram", ok=False)
    p8(b, "claim", "orders", "--agent", "Bram")
    assert "Bram" in p8(a, "status", "--cards")
    with socket.create_server(("127.0.0.1", 0), backlog=8) as dead:  # SYNC-1: the system accepts each connection and nobody ever answers it
        git(a, "remote", "set-url", "origin", "http://127.0.0.1:%d/origin.git" % dead.getsockname()[1])
        r = subprocess.run([sys.executable, P8, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a count of rows"], cwd=a,
                           env=dict(ENV, GIT_HTTP_LOW_SPEED_TIME="1"), capture_output=True, text=True, timeout=20)
        assert r.returncode != 0 and "Only this clone's board holds" in r.stderr and "demo/orders/interface.py" in r.stderr, r.stdout + r.stderr
        assert "logged" not in r.stdout  # a write origin does not hold is never reported as done
        dead.settimeout(0.2)
        dead.accept()[0].close()
        with pytest.raises(TimeoutError):
            dead.accept()  # what else the command would ask origin did not wait again
    git(a, "remote", "set-url", "origin", origin)
    hook = tmp_path / "origin.git" / "hooks" / "pre-receive"
    hook.write_text("#!/bin/sh\nexit 1\n")
    hook.chmod(0o755)
    r = subprocess.run([sys.executable, P8, "say", "note", "--agent", "Ada", "--text", "declined"], cwd=a, env=ENV, capture_output=True, text=True)
    assert r.returncode != 0 and "origin did not take the board's push" in r.stderr and "declined" in r.stderr, r.stdout + r.stderr
    hook.unlink()
    p8(a, "sync")  # the next command delivers what was left on this clone's board, oldest first
    assert "a count of rows" in p8(b, "needs")
    assert "declined" in p8(b, "hear", "--last", "3")
    p8(a, "init")  # the board as the schematic draws it, and the guard
    trace = tmp_path / "starts"
    r = subprocess.run([sys.executable, P8, "say", "note", "--agent", "Ada", "--text", "one fetch"], cwd=a, env=dict(ENV, GIT_TRACE=str(trace)),
                       capture_output=True, text=True)
    lines = trace.read_text().splitlines()
    assert r.returncode == 0 and [l for l in lines if "built-in: git fetch" in l].__len__() == 1, "\n".join(lines)
    assert not [l for l in lines if "run_command" in l and ("pre-push" in l or "maintenance" in l)], "\n".join(lines)
    p8(b, "sync")
    assert "one fetch" in p8(b, "hear", "--last", "1")  # the push that ran no hook reached origin
    git(a, "commit", "-q", "--allow-empty", "-m", "straight to main")
    refused = subprocess.run(["git", "push", "origin", "HEAD:refs/heads/main"], cwd=a, capture_output=True, text=True)
    assert refused.returncode != 0 and "pull_requests" in refused.stderr


def test_a_replayed_release_takes_the_lease_away(tmp_path):
    """STORY-3: with SYNC-4, an event that gave a file lease back and is replayed on a board that moved meanwhile takes the
    lease file out of origin's board, and every object of the board can still be read, on origin and in the clone. A
    board this clone built that is not whole is never pushed."""
    a, origin, b = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "sync")
    git(str(tmp_path), "clone", "-q", origin, b)
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada")
    p8(b, "say", "note", "--agent", "Bram", "--text", "origin moves")
    r = subprocess.run([sys.executable, P8, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada", "--close"], cwd=a,
                       env=dict(ENV, P8_OFFLINE="1"), capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    p8(a, "sync")  # the release is replayed on top of Bram's note
    for where in (origin, a):  # origin's board and the clone's both read whole
        whole = subprocess.run(["git", "fsck", "--connectivity-only", "--no-dangling"], cwd=where, capture_output=True, text=True)
        assert whole.returncode == 0, whole.stdout + whole.stderr
    held = subprocess.run(["git", "ls-tree", "-r", "--name-only", "p8-board"], cwd=origin, capture_output=True, text=True).stdout
    assert "leases/files/demo/store" not in held, held
    tree = subprocess.run(["git", "mktree", "--missing"], cwd=a, input="100644 blob %s\tx.json\n" % ("0" * 40), capture_output=True, text=True).stdout.strip()
    bad = subprocess.run(["git", "commit-tree", tree, "-p", "p8-board", "-m", "a tree naming no blob"], cwd=a, capture_output=True, text=True,
                         env=dict(ENV, GIT_AUTHOR_NAME="x", GIT_AUTHOR_EMAIL="x@x", GIT_COMMITTER_NAME="x", GIT_COMMITTER_EMAIL="x@x")).stdout.strip()
    git(a, "update-ref", "refs/heads/p8-board", bad)
    r = subprocess.run([sys.executable, P8, "sync"], cwd=a, env=ENV, capture_output=True, text=True)
    assert r.returncode != 0 and "not whole, so nothing was pushed" in r.stderr, r.stdout + r.stderr  # SYNC-4: a bad tree never leaves the machine
    assert bad not in subprocess.run(["git", "rev-parse", "p8-board"], cwd=origin, capture_output=True, text=True).stdout
