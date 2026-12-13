"""Story of the sync module: one board shared through origin."""
import socket, subprocess, sys

import pytest
from story_kit import ENV, P8, designed, git, p8


def test_two_devices_share_one_board(tmp_path):
    """STORY-3: two clones see the same board through origin, and a card claimed on both goes to one of them.
    With SYNC-1, a command whose connection to origin died gives it up once, goes on with the local board, and the next sync sends what it made."""
    a, origin, b = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "sync")
    git(str(tmp_path), "clone", "-q", origin, b)
    assert "open" in p8(b, "board")  # a fresh clone reads the board with no setup
    offline = dict(ENV, P8_OFFLINE="1")
    for where, who in ((a, "Ada"), (b, "Bram")):  # both claim the same card before either has synced
        r = subprocess.run([sys.executable, P8, "claim", "store", "--agent", who], cwd=where, env=offline, capture_output=True, text=True)
        assert r.returncode == 0, r.stdout + r.stderr
    p8(a, "sync")
    assert "dropped" in p8(b, "sync")  # the second claim to reach origin loses and is told so
    board = p8(b, "board")
    assert "Ada" in board and "Bram" not in board
    assert "occupied by Ada" in p8(b, "claim", "store", "--agent", "Bram", ok=False)
    p8(b, "claim", "orders", "--agent", "Bram")
    assert "Bram" in p8(a, "board")
    with socket.create_server(("127.0.0.1", 0), backlog=8) as dead:  # SYNC-1: the system accepts each connection and nobody ever answers it
        git(a, "remote", "set-url", "origin", "http://127.0.0.1:%d/origin.git" % dead.getsockname()[1])
        r = subprocess.run([sys.executable, P8, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a count of rows"], cwd=a,
                           env=dict(ENV, GIT_HTTP_LOW_SPEED_TIME="1"), capture_output=True, text=True, timeout=20)
        assert r.returncode == 0 and "could not reach origin, working on the local board" in r.stdout, r.stdout + r.stderr
        dead.settimeout(0.2)
        dead.accept()[0].close()
        with pytest.raises(TimeoutError):
            dead.accept()  # what else the command would ask origin did not wait again
    git(a, "remote", "set-url", "origin", origin)
    p8(a, "sync")
    assert "a count of rows" in p8(b, "needs")
