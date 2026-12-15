# covers: tool-claim, tool, tool-clauses
"""Stories of the claim module: a box, how it grows, and what a commit takes from it. How a commit reaches the trunk is
in test_commit_story.py, split off so each file stays well inside the seconds a story may cost."""
import os

from test_needs_story import asked, closed_without_a_commit

from story_kit import designed, git, head, p8, put, run, schematic, status


def test_a_box_grows_and_a_commit_takes_only_its_own(tmp_path):
    """P8-27: a command that went answers its old name with one line that says what to use instead, and ends with status 1.
    P8-30: p8 init with nothing after it, inside a project, brings the board in step with the schematic, as p8 init-board did, and installs the push guard, as p8 guard did.
    P8-32: p8 claim <card> --module M --why W grows a card its holder holds by one module, as p8 extend did, and says why it is wanted."""
    a = designed(tmp_path, "store,orders,api")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "claim", "orders", "--agent", "Bram")
    # SRF-15: an agent grows where it may work only with p8 claim --module, granted at once, since a module is shared and only files and contracts are held.
    out = p8(a, "claim", "store", "--module", "api", "--agent", "Ada", "--why", "the store needs a route to seed it")
    assert "demo/api/" in out and "tests/api/" in out  # granted at once, and the box is the modules' homes
    assert "module api, where card store (Ada) works, nobody has it open" in p8(a, "who", "demo/api/_impl/__init__.py")
    p8(a, "open", "orders", "tests/orders/__init__.py", "--agent", "Bram")
    assert "extended store into the module orders" in p8(a, "claim", "store", "--module", "orders", "--agent", "Ada", "--why", "wanted to fix orders")
    r = run(a, "open", "store", "tests/orders/__init__.py", "--agent", "Ada")  # Bram's open file is his: the lease refuses it at once
    assert r.returncode == 3 and "occupied: the file tests/orders/__init__.py is held by Bram on card orders" in r.stdout and "Its lease runs out in" in r.stdout
    # HOLD-8: who and need answer as the open was answered, from the one lease decision
    both = p8(a, "who", "tests/orders/__init__.py", "notes.txt").splitlines()  # one line for each path, in the order asked
    assert "leased by Bram on card orders until " in both[0] and both[1].startswith("notes.txt: a hole") and p8(a, "--version").startswith("p8 0.")
    assert "tests/orders/__init__.py is leased by Bram on card orders" in p8(a, "need", "tests/orders/__init__.py", "--agent", "Ada", "--why", "a word")
    r = run(a, "claim", "store", "--module", "demo/api/x.py", "--agent", "Ada", "--why", "a path is not a module")
    assert r.returncode == 1 and "takes a module, never a path" in r.stderr  # SRF-9
    assert run(a, "claim", "store", "--module", "api", "--agent", "Ada").stderr == 'p8: say why the card needs the module: --why "..."\n'
    assert run(a, "extend", "store", "api", "--agent", "Ada", "--why", "w").stderr.startswith("p8: there is no command extend any more. Use: p8 claim <card> --module")
    schematic(a, lambda s: s["cards"].append({"id": "late", "module": "api", "title": "Drawn late", "surface": ["api"]}))
    git(a, "commit", "-q", "-am", "a card drawn late")
    assert "board ready: 4 cards" in p8(a, "init") and "late               open" in p8(a, "status", "--cards")
    with open(os.path.join(a, ".git", "hooks", "pre-push")) as f:
        assert f.read().startswith("#!/bin/sh\n# Installed by p8 guard.")
    assert run(a, "guard").stderr.startswith("p8: there is no command guard any more. Use: p8 init")
    assert run(a, "init-board").stderr == "p8: there is no command init-board any more. Use: p8 init, inside the project and with nothing after it\n"
    assert "where card store (Ada) works" in p8(a, "who", "demo/api/_impl/__init__.py")  # an extension outlives a reading of the schematic
    assert len(p8(a, "hear", "--kind", "extend").splitlines()) == 2  # SRF-2: granted or refused, every extension is recorded
    r = run(a, "delta", "--agent", "Ada")
    assert r.returncode == 1 and r.stderr == "p8: there is no command delta any more. Use: git status, and p8 who <path>... for where each file falls\n"
    put(a, "store", "Ada", {"tests/store/__init__.py": "# changed\n", "tests/store/words.txt": "new\n"})
    put(a, "orders", "Bram", {"tests/orders/__init__.py": "# changed\n"})
    for path, text in (("demo/api/interface.py", "# changed\n"), ("notes.txt", "a hole\n")):  # nobody holds these, so nobody can put them
        with open(os.path.join(a, path), "a") as f:
            f.write(text)
    # P8-9: p8 commit refuses to commit while changed files sit in no box, unless told to leave them.
    before = head(a)
    r = run(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "store: words")
    assert r.returncode == 4, r.stdout + r.stderr
    assert "notes.txt: in no box, not committed" in r.stdout and "p8 need .p8/schematic.json --agent Ada" in r.stdout
    assert 'extend your box with: p8 claim store --module contracts --agent Ada --why "..."' in r.stdout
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
    p8(a, "init")
    assert "Ada is working on store (module orders)" in p8(a, "status")

    a, b = asked(tmp_path / "close-needs")
    p8(a, "cut", "needs-contracts", "--module", "contracts", "--surface", "contracts", "--title", "Close needs", "--agent", "Ada")
    p8(a, "claim", "needs-contracts", "--agent", "Ada")
    closed_without_a_commit(a, b)
    assert "[needs 1, answered 1]" in p8(a, "status", "--cards")
