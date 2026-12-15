# covers: tool-claim, tool, tool-clauses
"""Stories of the claim module: how a commit reaches the trunk, verified and recorded, and what closes its card. Split
from test_claim_story.py so each file stays well inside the seconds a story may cost."""
import json, os, subprocess, sys

from story_kit import P8, adr, git, head, more, p8, project, put, run

STORE = "demo/store/_impl/__init__.py"


def ready(tmp_path, *messages: str) -> str:
    """A project where Ada has put one file of the card store, over a trunk with these messages."""
    a = project(tmp_path)
    for m in messages:
        git(a, "commit", "--allow-empty", "-q", "-m", m)
    put(a, "store", "Ada", {STORE: "def build() -> object:\n    return object()\n"})
    return a


def commit(a: str, message: str) -> "subprocess.CompletedProcess[str]":
    return run(a, "commit", "store", "--agent", "Ada", "-m", message)


def spent(tmp_path, monkeypatch) -> None:
    """COM-4: a Clause line whose id an earlier commit introduced is refused before anything is verified, with that commit and the next free id,
    unless the message supersedes the id. COM-5: the Supersedes line is written above the clause it makes room for, so the new text is the live one."""
    a = ready(tmp_path, "store: one\n\nClause: TRK-6: the old text\nClause: TRK-9: rows are sorted", "store: two\n\nSupersedes: TRK-9")
    ran = os.path.join(str(tmp_path), "ran")
    p8(a, "set", "verify.commands", json.dumps(["touch " + ran])); p8(a, "set", "verify.mode", '"strict"')
    git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    first = subprocess.run(["git", "log", "--format=%h", "--abbrev=8", "--grep=Clause: TRK-6"], cwd=a, capture_output=True, text=True).stdout.strip()
    before, starts = head(a), str(tmp_path / "starts")
    monkeypatch.setenv("GIT_TRACE", starts)
    r = commit(a, "store: build\n\nClause: TRK-6: the new text\nClause: TRK-9: a retired id\nClause: STO-1: a row is read back")
    monkeypatch.delenv("GIT_TRACE")
    assert r.returncode == 1 and head(a) == before and not os.path.exists(ran), r.stdout + r.stderr
    assert "TRK-6: the commit %s already introduced it: the old text" % first in r.stderr
    assert "The next free id is TRK-10. If this text replaces that one, add the line: Supersedes: TRK-6" in r.stderr
    assert "TRK-9: the commit %s already introduced it" % first in r.stderr and "The next free id is TRK-11." in r.stderr
    assert "STO-1" not in r.stderr
    with open(starts) as f:  # one read of the history, however many clauses there are
        assert sum("--format=%H%n%B%n==END==" in l and "built-in: git log" in l for l in f) == 1
    r = commit(a, "store: build\n\nClause: STO-1: a row is read back\nClause: STO-1: rows are sorted")
    assert r.returncode == 1 and "STO-1: this message introduces it twice. The next free id is STO-2." in r.stderr and head(a) == before
    r = commit(a, "store: build\n\nClause: TRK-6: the new text\nSupersedes: TRK-6")
    assert r.returncode == 0 and os.path.exists(ran), r.stdout + r.stderr
    assert "TRK-6   the new text" in p8(a, "check", "--clauses") and "the old text" not in p8(a, "check", "--clauses")


def taken_back(tmp_path) -> None:
    """COM-6: a commit that failed never introduced its clauses, so the same message is taken once the work is fixed, and
    an id that reached the trunk while a commit was verified refuses that commit."""
    a = ready(tmp_path)
    p8(a, "set", "verify.mode", '"strict"'); p8(a, "set", "verify.commands", '["false"]')
    git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    said = "store: build\n\nClause: STO-1: a row is read back"
    assert "was taken back" in commit(a, said).stdout
    other = "cd %s && git commit -q --allow-empty -m 'store: theirs' -m 'Clause: STO-1: theirs'" % a
    p8(a, "set", "verify.commands", json.dumps([other])); git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    r = commit(a, said)
    assert r.returncode == 1 and "already introduced it: theirs" in r.stderr and "that landed while" in r.stderr, r.stdout + r.stderr
    assert subprocess.run(["git", "log", "-1", "--format=%s"], cwd=a, capture_output=True, text=True).stdout == "store: theirs\n"
    p8(a, "set", "verify.commands", '["true"]'); git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    assert commit(a, said.replace("STO-1", "STO-2")).returncode == 0
    git(a, "update-ref", "refs/remotes/origin/main", "HEAD"); git(a, "reset", "-q", "--soft", "HEAD~1"); git(a, "reset", "-q")
    r = commit(a, said.replace("STO-1", "STO-2"))  # origin's trunk, as last fetched, spends an id too
    assert r.returncode == 1 and "The next free id is STO-3." in r.stderr


# Bo's whole commit is made while Ada's is, between the last file she stages and her tree, by a process of the same id
AT_ONCE = """
import os, sys
sys.path.insert(0, sys.argv[1])
from p8lib.claim import committing as c
ask, seen = c.git, []
def git(*words, **more):
    if words[0] == "write-tree" and not seen:
        seen.append("")
        seen[0] = c.built(["bo"], "bo", "Bo", sys.argv[2])
    return ask(*words, **more)
c.git = git
print(c.built(["ada"], "ada", "Ada", sys.argv[2]), seen[0])
"""


def side_by_side(tmp_path) -> None:
    """TXN-31: two commits made at once each hold their own files alone, also where both processes have one id, as in two containers on one folder."""
    a = project(tmp_path)
    for name in ("ada", "bo"):
        with open(os.path.join(a, name), "w") as f:
            f.write(name)
    base = head(a).strip()
    r = subprocess.run([sys.executable, "-c", AT_ONCE, os.path.dirname(P8), base], cwd=a, capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    held = [subprocess.run(["git", "diff", "--name-only", base, c], cwd=a, capture_output=True, text=True).stdout.split() for c in r.stdout.split()]
    assert held == [["ada"], ["bo"]]
    assert not [f for f in os.listdir(os.path.join(a, ".git", "p8")) if f.startswith("index-")]


def test_a_commit_reaches_the_trunk_only_verified_and_recorded(tmp_path, monkeypatch):
    """BLD-17: every commit made through the tool is made beside the trunk, built and tested from a clean copy of itself, recorded on
    the board and only then made the trunk, so one that fails never reaches it and one stopped at any point leaves no commit there that the record does not name.
    With what closes a card and what follows: DONE-2, a done card is not claimed again, BRD-5, the board folds it, TST-5, its tests
    are the ones the schematic gives its module, DONE-5, a verification its commit kept on a trunk that moved says what it ran, and LIST-3, the clauses it added that no test names are said.
    With COM-4, COM-5 and COM-6, a clause id that was introduced once is not introduced again in silence. With TXN-31, two commits made at once share nothing."""
    side_by_side(tmp_path / "both")
    spent(tmp_path / "spent", monkeypatch); taken_back(tmp_path / "back")  # merged here: both stories catch a commit that may not reach the trunk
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
    # BRD-5: the finished card is a count on the board, and the need it still owes an answer is not lost with it. P8-28: the cards
    # come before the state, and p8 board, gone, says so
    assert run(a, "board").stderr == "p8: there is no command board any more. Use: p8 status --cards, and --all for the finished cards too\n"
    p8(a, "needs", "--take", "demo/app.py", "--agent", "Cy", "--card", "wire")
    board, every = p8(a, "status", "--cards"), p8(a, "status", "--cards", "--all")
    assert "finished cards: 1, 1 of them with a need not answered yet. List them: p8 status --cards --all" in board.splitlines() and "Wire it" not in board
    assert board.index("finished cards: 1") < board.index(" agents working of ")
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
    # DONE-5: a commit that landed on a trunk that moved while it was verified, meeting none of it, is recorded with what that verification said
    p8(a, "set", "verify.commands", json.dumps(["git -C %s commit -q --allow-empty -m theirs" % a, "echo '1 passed'"]))
    git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    p8(a, "cut", "again", "--module", "app", "--title", "Again", "--surface", "app", "--agent", "Cy"); p8(a, "claim", "again", "--agent", "Cy")
    put(a, "again", "Cy", more(a, "demo/app.py", "AGAIN = True\n"))
    assert "meets none of it: 1 passed" in p8(a, "commit", "again", "--agent", "Cy", "-m", "app: again") + p8(a, "hear", "--kind", "verified", "--last", "1")
    p8(a, "done", "again", "--agent", "Cy")
