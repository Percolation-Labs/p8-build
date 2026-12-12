"""The story of one holder: a module is in one card's hands, a nested project is its own, and a card closes on a commit."""
import os

from story_kit import designed, git, p8, run, schematic, status


def test_a_module_has_one_holder_so_a_commit_carries_one_agents_work(tmp_path):
    """HOLD-1: a module has one holder at a time: claim and extend refuse a module that a card in play holds, and say who holds it.
    With HOLD-2, a nested project's files are never an outer card's, and HOLD-3, a card with no commit does not close."""
    a = designed(tmp_path, "store,orders")
    shop = os.path.join(a, "examples", "shop")
    p8(a, "init", shop, "--package", "shop", "--modules", "stock")
    schematic(a, lambda s: (s["modules"].append({"id": "examples", "homes": ["examples"], "files": []}),
                            s["cards"].append({"id": "root", "module": "examples", "title": "Everything", "surface": ["examples", "store"]})))
    with open(os.path.join(a, "examples", "README.md"), "w") as f:
        f.write("examples\n")
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "design the shop inside")
    p8(a, "init-board")
    p8(a, "claim", "root", "--agent", "Cy")
    r = run(a, "claim", "store", "--agent", "Ada")  # HOLD-1: the wide card holds the module, so its own card cannot be taken too
    assert r.returncode == 3 and "occupied: the module store is held by Cy on card root" in r.stdout and "p8 need <path> --agent Ada" in r.stdout
    r = run(a, "done", "root", "--agent", "Cy")  # HOLD-3: nothing was committed on the card, so there is nothing to close
    assert r.returncode == 1 and "no commit carries 'Card: root'" in r.stderr and "root               doing" in p8(a, "board")
    p8(shop, "claim", "stock", "--agent", "Dee")  # HOLD-2: the shop's own card holds the shop's files
    with open(os.path.join(shop, "tests", "stock", "__init__.py"), "a") as f:
        f.write("# Dee's unfinished work\n")
    git(a, "add", "examples/shop/tests/stock/__init__.py")
    with open(os.path.join(a, "examples", "README.md"), "a") as f:
        f.write("one line\n")
    assert "inside the nested project examples/shop" in p8(a, "who", "examples/shop/tests/stock/__init__.py")
    assert "examples/shop" not in p8(a, "delta", "--agent", "Cy")
    assert "1 files" in p8(a, "commit", "root", "--agent", "Cy", "--no-verify", "-m", "examples: one line")
    assert status(a) == "M  examples/shop/tests/stock/__init__.py\n"  # Dee's staged file is still Dee's to commit
    assert "1 files" in p8(shop, "commit", "stock", "--agent", "Dee", "--no-verify", "-m", "stock: Dee's work")
    assert "no commit carries" not in run(a, "done", "root", "--agent", "Cy").stderr  # the card has its commit now
