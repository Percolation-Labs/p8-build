# covers: tool-claim, tool, tool-clauses
"""Stories of the claim module: a box, how it grows, and what a commit takes from it. How a commit reaches the trunk is
in test_commit_story.py, split off so each file stays well inside the seconds a story may cost."""
import os

from story_kit import designed, head, p8, put, run, schematic, status


def test_delta_shows_where_every_changed_file_falls(tmp_path):
    """SRF-8: p8 delta shows every changed file with the module and card it falls under."""
    a = designed(tmp_path, "store,orders,api")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "claim", "orders", "--agent", "Bram")
    # SRF-15: an agent grows where it may work only with p8 extend, granted at once, since a module is shared and only files and contracts are held.
    # Merged here: both stories catch a file taken for the wrong card, the extension by moving a module and delta by showing where each file falls.
    out = p8(a, "extend", "store", "api", "--agent", "Ada", "--why", "the store needs a route to seed it")
    assert "demo/api/" in out and "tests/api/" in out  # granted at once, and the box is the modules' homes
    assert "module api, where card store (Ada) works, nobody has it open" in p8(a, "who", "demo/api/_impl/__init__.py")
    p8(a, "open", "orders", "tests/orders/__init__.py", "--agent", "Bram")
    assert "extended store into the module orders" in p8(a, "extend", "store", "orders", "--agent", "Ada", "--why", "wanted to fix orders")
    r = run(a, "open", "store", "tests/orders/__init__.py", "--agent", "Ada")  # Bram's open file is his: the lease refuses it at once
    assert r.returncode == 3 and "occupied: the file tests/orders/__init__.py is held by Bram on card orders" in r.stdout and "Its lease runs out in" in r.stdout
    # HOLD-8: who and need answer as the open was answered, from the one lease decision
    both = p8(a, "who", "tests/orders/__init__.py", "notes.txt").splitlines()  # one line for each path, in the order asked
    assert "leased by Bram on card orders until " in both[0] and both[1].startswith("notes.txt: a hole") and p8(a, "--version").startswith("p8 0.")
    assert "tests/orders/__init__.py is leased by Bram on card orders" in p8(a, "need", "tests/orders/__init__.py", "--agent", "Ada", "--why", "a word")
    r = run(a, "extend", "store", "demo/api/x.py", "--agent", "Ada", "--why", "a path is not a module")
    assert r.returncode == 1 and "takes a module, never a path" in r.stderr  # SRF-9
    p8(a, "init-board")
    assert "where card store (Ada) works" in p8(a, "who", "demo/api/_impl/__init__.py")  # an extension outlives a reading of the schematic
    assert '"surface_extensions": 2' in p8(a, "export-board")  # SRF-2: granted or refused, every extension is counted
    assert run(a, "delta", "--agent", "Ada").returncode == 0  # nothing changed, nothing in the way
    put(a, "store", "Ada", {"tests/store/__init__.py": "# changed\n", "tests/store/words.txt": "new\n"})
    put(a, "orders", "Bram", {"tests/orders/__init__.py": "# changed\n"})
    for path, text in (("demo/api/interface.py", "# changed\n"), ("notes.txt", "a hole\n")):  # nobody holds these, so nobody can put them
        with open(os.path.join(a, path), "a") as f:
            f.write(text)
    r = run(a, "delta", "--agent", "Ada")
    groups = r.stdout.split("\n")
    assert r.returncode == 1, r.stdout + r.stderr
    assert groups[groups.index("inside your surface, will be committed: 1") + 1] == "  tests/store/__init__.py  module store, card store (Ada)"
    assert groups[groups.index("inside another card's surface: 1") + 1] == "  tests/orders/__init__.py  module orders, card orders (Bram)"
    assert groups[groups.index("inside a module nobody holds, extend to take it: 1") + 1] == "  demo/api/interface.py  module contracts, no card"  # a contract is no builder's
    assert groups[groups.index("in no module, a hole in the schematic: 1") + 1] == "  notes.txt  module -, no card"
    assert groups[groups.index("inside your surface and new, so the last commit does not have them: 1") + 1] == "  tests/store/words.txt  module store, card store (Ada)"
    everyone = run(a, "delta")
    assert everyone.returncode == 1 and "inside another card's surface: 3" in everyone.stdout
    # P8-9: p8 commit refuses to commit while changed files sit in no box, unless told to leave them. Merged here: both
    # stories catch a changed file outside every hold going unseen, delta by showing it and commit by refusing.
    before = head(a)
    r = run(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "store: words")
    assert r.returncode == 4, r.stdout + r.stderr
    assert "notes.txt: in no box, not committed" in r.stdout and "p8 need .p8/schematic.json --agent Ada" in r.stdout
    assert 'extend your box with: p8 extend store contracts --agent Ada --why "..."' in r.stdout
    assert head(a) == before  # nothing was committed
    out = p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "store: words", "--leave-unowned")
    assert "left 2 files for other cards" in out and "notes.txt" not in out and out.splitlines()[-1].startswith("committed")
    left = status(a)
    assert "?? notes.txt" in left and "demo/api/interface.py" in left and "tests/orders/__init__.py" in left and "tests/store" not in left
    # SRF-17: a card whose own commit removed its module is drawn under another one, and the board follows, so p8 done finds tests to run
    def without_store(s):
        s["modules"] = [m for m in s["modules"] if m["id"] != "store"]
        s["cards"][0].update(module="orders", surface=["orders"])
    schematic(a, without_store)
    assert "no module store in the schematic" in run(a, "test", "store", "--agent", "Ada").stderr
    p8(a, "init-board")
    assert "Ada is working on store (module orders)" in p8(a, "status")
