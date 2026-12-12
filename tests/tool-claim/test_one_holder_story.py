"""The story of one holder: a module is in one card's hands, the one escape when its holder stops, a nested project is
its own, and a card closes on a commit."""
import os, subprocess, sys

from story_kit import ENV, P8, designed, git, p8, run, schematic, status

SILENT = ("import sys; sys.path.insert(0, %r); from p8lib.gitio import Args; from p8lib.claim.parking import hand_back; "
          "hand_back(Args(card='root', agent='Jun', why='Cy was stopped mid-card'), {'state': 'silent', "
          "'last_sign_minutes_ago': 26, 'step': 2, 'of': 5, 'note': 'measuring the event log'})" % os.path.dirname(P8))


def test_a_module_has_one_holder_so_a_commit_carries_one_agents_work(tmp_path):
    """HOLD-1: a module has one holder at a time: claim and extend refuse a module that a card in play holds, and say who holds it.
    With HOLD-2, a nested project's files are never an outer card's, HOLD-3, a card with no commit does not close, and BACK-1,
    the one escape from the rule: a card whose holder gave no sign past the target is handed back and its modules are free."""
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
    p8(a, "need", "README.md", "--agent", "Cy", "--why", "a line about the examples")  # BACK-2: Cy says what blocks it, and then stops
    # BACK-1: while Cy is being heard from, nobody takes its card from it
    r = run(a, "hand-back", "root", "--agent", "Jun", "--why", "Cy was stopped mid-card")
    assert r.returncode == 1 and "Cy holds root and gave a sign" in r.stderr and "p8 status measures it" in r.stderr
    said = subprocess.run([sys.executable, "-c", SILENT], cwd=a, capture_output=True, text=True, env=ENV).stdout  # as it stands 26 minutes on
    assert "root is back on the board: open, with no holder, and the modules examples, store free." in said
    assert "the card root is open and in nobody's hands" in p8(a, "board")  # the hand-back is no fault; going unstaffed is
    assert "claimed store" in p8(a, "claim", "store", "--agent", "Ada")  # the stopped card's modules are free at once
    assert "    queued behind store" in p8(a, "board")
    p8(a, "hand-back", "store", "--agent", "Ada", "--why", "Dov takes it from here")  # a holder hands its own card back
    out = p8(a, "claim", "root", "--agent", "Dov")
    assert ("Handed back by Jun: Cy was stopped mid-card. Cy held it and left it at step 2 of 5: measuring the event log, "
            "silent for 26 minutes.") in out
