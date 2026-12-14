# covers: tool-claim, tool, tool-clauses
"""Stories of the claim module: how a commit reaches the trunk, verified and recorded, and what closes its card. Split
from test_claim_story.py so each file stays well inside testing.story_budget_secs."""
import os, subprocess, sys

from story_kit import adr, git, head, more, p8, project, put, run


def test_a_commit_reaches_the_trunk_only_verified_and_recorded(tmp_path):
    """BLD-17: every commit made through the tool is made beside the trunk, built and tested from a clean copy of itself, recorded on
    the board and only then made the trunk, so one that fails never reaches it and one stopped at any point leaves no commit there that the record does not name.
    With what closes a card and what follows: DONE-2, a done card is not claimed again, BRD-5, the board folds it, TST-5, its tests
    are the ones the schematic gives its module, and LIST-3, the clauses it added that no test names are said."""
    a = project(tmp_path)
    impl = os.path.join(a, "demo", "store", "_impl", "__init__.py")
    body = 'import os\n\nWORDS = open(os.path.join(os.path.dirname(__file__), "..", "..", "words.txt")).read()\n\n\ndef build() -> object:\n    return object()\n'
    put(a, "store", "Ada", {"demo/store/_impl/__init__.py": body})
    with open(os.path.join(a, "demo", "words.txt"), "w") as f:
        f.write("the build needs this file, and it is in no module\n")
    assert subprocess.run([sys.executable, "-m", "pytest", "-q", "tests"], cwd=a, capture_output=True).returncode == 0  # the working folder builds
    before = head(a)
    r = run(a, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")
    assert r.returncode == 5, r.stdout + r.stderr
    assert "FileNotFoundError" in r.stdout and "was taken back" in r.stdout
    assert head(a) == before
    assert open(impl).read() == body and os.path.exists(os.path.join(a, "demo", "words.txt"))  # nothing was lost
    os.remove(os.path.join(a, "demo", "words.txt"))
    put(a, "store", "Ada", {"demo/store/_impl/__init__.py": body.replace('"..", "..", "words.txt"', '"words.txt"'), "demo/store/_impl/words.txt": "one\n"})
    assert p8(a, "commit", "store", "--agent", "Ada", "-m", "store: build").splitlines()[-1].startswith("committed")  # whole, it passes from a clean copy
    assert "pr/x" in p8(a, "pr", "x", "--title", "ADR: x", "--body", adr(tmp_path))  # the commit was verified when it was made, so it can be delivered
    # HOLD-5: the module app has no tests of its own, so closing its card takes the verification its commit has just had
    other = os.path.join(a, "demo", "orders", "_impl", "__init__.py")
    os.makedirs(os.path.dirname(other))
    with open(other, "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "orders: build")
    p8(a, "cut", "wire", "--module", "app", "--title", "Wire it", "--surface", "app", "--agent", "Cy"); p8(a, "claim", "wire", "--agent", "Cy")
    put(a, "wire", "Cy", more(a, "demo/app.py", "\nWIRED = True\n"))
    p8(a, "commit", "wire", "--agent", "Cy", "-m", "app: wired\n\nClause: ACC-1: the app says it is wired\nClause: ACC-2: and says it once\n\nCo-Authored-By: Di <di@p8.local>")
    read = subprocess.run(["git", "log", "-1", "--format=%(trailers:only)"], cwd=a, capture_output=True, text=True).stdout
    assert read.split("\n")[:3] == ["Co-Authored-By: Di <di@p8.local>", "Card: wire", "Agent: Cy"]  # COM-3
    test = {"tests/acceptance/test_words.py": 'def test_words() -> None:\n    """ACC-1: it is wired."""\n'}
    put(a, "wire", "Cy", test)
    out = p8(a, "done", "wire", "--agent", "Cy")  # LIST-3: what the card promised and nothing guards is said, and refuses nothing
    assert "no test names 1 of the clauses this card added: ACC-2." in out
    assert '"secs": 0.0}' in p8(a, "hear", "--kind", "test", "--last", "1")
    # DONE-2: the last holder cannot claim the finished card again by accident, and its module reads as free
    r = run(a, "claim", "wire", "--agent", "Cy")
    assert r.returncode == 1 and "wire is done, closed by Cy" in r.stderr and "p8 cut <new-card> --module app" in r.stderr and "--surface app --agent Cy" in r.stderr
    assert p8(a, "who", "demo/app.py") == "demo/app.py: module app, where no card in hand works, nobody has it open\n"
    said = p8(a, "need", "demo/app.py", "--agent", "Ada", "--why", "a second word")
    assert "demo/app.py is in the module app, which nobody holds." in said
    # BRD-5: the finished card is a count on the board, and the need it still owes an answer is not lost with it
    p8(a, "take", "demo/app.py", "--agent", "Cy", "--card", "wire")
    board, every = p8(a, "board"), p8(a, "board", "--all")
    assert "finished cards: 1, 1 of them with a need not answered yet. List them: p8 board --all" in board.splitlines() and "Wire it" not in board
    assert "wire               done   Cy         Wire it [needs 1, answered 0]" in every.splitlines() and "finished cards" not in every
    p8(a, "cut", "more", "--module", "app", "--title", "More", "--surface", "app", "--agent", "Cy")
    # TST-5: p8 test runs the folder the schematic gives a module, and p8 done takes the same one
    assert "1 passed" in p8(a, "test", "app", "--agent", "Cy")
    assert "no module nowhere in the schematic" in run(a, "test", "nowhere", "--agent", "Cy").stderr
    p8(a, "park", "more", "--why", "later"); p8(a, "claim", "more", "--agent", "Cy")  # a parked card is not done, so it is taken up again
    put(a, "more", "Cy", {**test, **more(a, "demo/app.py", "MORE = True\n")})
    p8(a, "commit", "more", "--agent", "Cy", "--no-verify", "-m", "app: more")
    r = run(a, "done", "more", "--agent", "Cy")  # DONE-3: a card never closes on work the record holds no verification of
    assert r.returncode == 1 and "holds no verification of" in r.stderr and "p8 verify --agent Cy" in r.stderr, r.stdout + r.stderr
    p8(a, "verify", "--agent", "Cy"); p8(a, "done", "more", "--agent", "Cy")  # the verification is on the record now, and done takes it
    p8(a, "set", "verify.commands", '["false"]'); p8(a, "set", "verify.mode", '"strict"')  # strict runs every command of verify.commands
    git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    assert "`false` fails on the committed work" in run(a, "verify").stderr
    seen = os.path.join(str(tmp_path), "trunk-while-verified")
    p8(a, "set", "verify.commands", '["git rev-parse main > %s"]' % seen)
    git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    before = head(a)
    put(a, "store", "Ada", more(a, "demo/store/_impl/__init__.py", "# once more\n"))
    p8(a, "commit", "store", "--agent", "Ada", "-m", "store: once more")
    assert open(seen).read() == before != head(a)  # while the commit was verified the trunk had not moved
