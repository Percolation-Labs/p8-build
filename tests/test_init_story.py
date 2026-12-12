"""Acceptance story for P8 Build itself: a new developer starts a project and an agent can work in it."""
import os, subprocess, sys

P8 = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools", "p8.py")


def p8(cwd, *args, ok=True):
    r = subprocess.run([sys.executable, P8, *args], cwd=cwd, capture_output=True, text=True)
    assert (r.returncode == 0) == ok, r.stdout + r.stderr
    return r.stdout


def test_a_new_project_is_ready_for_an_agent(tmp_path):
    """STORY-1: after init, an agent can claim a card, build inside its box, commit and close the card."""
    root = str(tmp_path / "demo")
    p8(str(tmp_path), "init", root, "--package", "demo", "--modules", "store,orders")
    subprocess.run(["git", "add", "-A"], cwd=root, check=True)
    subprocess.run(["git", "-c", "user.name=design", "-c", "user.email=design@p8.local", "commit", "-q", "-m", "design"], cwd=root, check=True)
    assert "open" in p8(root, "board")
    p8(root, "check")
    p8(root, "claim", "store", "--agent", "Ada")
    assert "occupied by Ada" in p8(root, "claim", "store", "--agent", "Bram", ok=False)
    p8(root, "done", "store", "--agent", "Ada", ok=False)  # nothing built yet, so the card stays open
    impl = os.path.join(root, "demo", "store", "_impl")
    os.makedirs(impl)
    with open(os.path.join(impl, "__init__.py"), "w") as f:
        f.write("def build():\n    return object()\n")
    with open(os.path.join(root, "demo", "orders", "interface.py"), "a") as f:
        f.write("# an edit outside the box\n")
    p8(root, "commit", "store", "--agent", "Ada", "-m", "store: build")
    p8(root, "done", "store", "--agent", "Ada")
    assert "1 files committed by agents, 0 outside their box" in p8(root, "audit")
    dirty = subprocess.run(["git", "status", "--porcelain"], cwd=root, capture_output=True, text=True).stdout
    assert "demo/orders/interface.py" in dirty  # the edit outside the box was left out of the commit


def test_init_refuses_an_existing_project(tmp_path):
    """STORY-2: init never overwrites a project."""
    root = str(tmp_path / "demo")
    p8(str(tmp_path), "init", root, "--package", "demo", "--modules", "store")
    p8(str(tmp_path), "init", root, "--package", "demo", "--modules", "store", ok=False)


def _git(cwd, *args):
    subprocess.run(["git", "-c", "user.name=design", "-c", "user.email=design@p8.local", *args], cwd=cwd, check=True, capture_output=True)


def test_two_devices_share_one_board(tmp_path):
    """STORY-3: two clones see the same board through origin, and a card claimed on both goes to one of them."""
    origin, a, b = str(tmp_path / "origin.git"), str(tmp_path / "a"), str(tmp_path / "b")
    _git(str(tmp_path), "init", "-q", "--bare", "-b", "main", origin)
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store,orders")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    _git(a, "remote", "add", "origin", origin); _git(a, "push", "-q", "origin", "main")
    p8(a, "sync")
    _git(str(tmp_path), "clone", "-q", origin, b)
    assert "open" in p8(b, "board")  # a fresh clone reads the board with no setup
    offline = dict(os.environ, P8_OFFLINE="1")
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
