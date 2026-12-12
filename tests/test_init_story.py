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
