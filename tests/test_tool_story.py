"""The story of the whole tool: a new developer starts a project and an agent can work in it."""
import os

from story_kit import designed, p8, run, status


def test_a_new_project_is_ready_for_an_agent(tmp_path):
    """STORY-1, STORY-2: after init, which never overwrites a project, an agent can claim a card, build inside its box, commit and close the card."""
    root = designed(tmp_path, "store,orders")
    again = run(str(tmp_path), "init", root, "--package", "demo", "--modules", "store,orders")
    assert again.returncode != 0 and "is already a project" in again.stderr  # STORY-2: refused by the rule, not by a crash
    assert "open" in p8(root, "board")
    p8(root, "check")
    p8(root, "claim", "store", "--agent", "Ada")
    assert "occupied by Ada" in p8(root, "claim", "store", "--agent", "Bram", ok=False)
    p8(root, "done", "store", "--agent", "Ada", ok=False)  # nothing built yet, so the card stays open
    impl = os.path.join(root, "demo", "store", "_impl")
    os.makedirs(impl)
    with open(os.path.join(impl, "__init__.py"), "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    with open(os.path.join(root, "demo", "orders", "interface.py"), "a") as f:
        f.write("# an edit outside the box\n")
    p8(root, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")
    p8(root, "done", "store", "--agent", "Ada")
    assert "1 files committed by agents, 0 outside their box" in p8(root, "audit")
    assert "demo/orders/interface.py" in status(root)
