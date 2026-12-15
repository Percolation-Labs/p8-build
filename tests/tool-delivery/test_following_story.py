# covers: tool-delivery, tool-claim
"""Stories of a clone that follows the trunk: what it takes in, and the way out when its own commit disagrees, which loses nothing."""
import json, os, subprocess, sys
from pathlib import Path

from test_transaction_story import quiet_on_another_clone

from story_kit import ENV, P8, adr, designed, git, head, p8, put, run, schematic, status

WORDS, MORE, NOTE = "demo/store/_impl/words.py", "demo/store/_impl/more.py", "demo/store/_impl/note.py"
AS_BO = ("-c", "user.name=Bo", "-c", "user.email=bo@p8.local")


def said(cwd: str, *args: str) -> str:
    """What one Git command printed."""
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True).stdout


def write(root: str, path: str, text: str) -> None:
    """One file of a checkout."""
    os.makedirs(os.path.dirname(os.path.join(root, path)), exist_ok=True)
    with open(os.path.join(root, path), "w") as f:
        f.write(text)


def two_clones(tmp_path: Path) -> tuple[str, str]:
    """Ada's clone, where she holds store and has committed its words, and a second clone in step with it."""
    a, two = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "two")
    p8(a, "claim", "store", "--agent", "Ada")
    put(a, "store", "Ada", {WORDS: 'WORDS = ["one"]\n', "demo/store/_impl/__init__.py": '"""Store."""\n'})
    p8(a, "commit", "store", "--agent", "Ada", "-m", "store: words")
    git(a, "push", "-q", "--no-verify", "origin", "main")
    git(str(tmp_path), "clone", "-q", str(tmp_path / "origin.git"), two)
    return a, two


def lands(two: str, path: str, text: str | None, subject: str) -> None:
    """The second clone changes or removes one file, and the trunk on origin has it."""
    git(two, "pull", "-q", "--rebase", "origin", "main")
    git(two, "rm", "-q", path) if text is None else write(two, path, text)
    git(two, "add", "-A"); git(two, *AS_BO, "commit", "-q", "-m", subject)
    git(two, "push", "-q", "--no-verify", "origin", "HEAD:main")


def space(a: str, commit: str) -> str:
    """Where a commit is resolved."""
    return os.path.join(a, ".git", "p8", "resolve", commit[:12])


def a_disagreement(tmp_path: Path) -> None:
    """TXN-26: p8 follow lays a commit that disagrees with the trunk out in a checkout of its own, and the commit lands as resolved there, with its author, time and trailers.
    With TXN-27: main as it was is kept on a local ref that is named. With TXN-34: a resolution that fails its verification moves nothing, and is fixed where it was made."""
    a, two = two_clones(tmp_path)
    lands(two, WORDS, 'WORDS = ["one", "theirs"]\n', "store: a word of theirs")
    put(a, "store", "Ada", {MORE: "MORE = 1\n"})
    p8(a, "commit", "store", "--agent", "Ada", "-m", "store: more")
    write(a, WORDS, 'WORDS = ["one", "ours"]\n')
    git(a, "-c", "user.name=Ada", "-c", "user.email=ada@p8.local", "commit", "-q", "-am", "store: a word of ours\n\nCard: store\nAgent: Ada")
    mine, was = head(a).strip(), said(a, "log", "-1", "--format=%an %ae %at %B")
    r = run(a, "open", "store", WORDS, "--agent", "Ada")  # the open follows first, and this is where the clone was stuck
    assert r.returncode != 0 and "nothing was opened" in r.stdout and head(a).strip() == mine and status(a) == ""
    there = space(a, mine)
    assert r.stderr.strip().endswith("Resolve them in %s, then: p8 follow --agent Ada" % there), r.stderr
    marked = open(os.path.join(there, WORDS)).read()
    assert "<<<<<<<" in marked and "theirs" in marked and "ours" in marked
    other = run(a, "follow", "--agent", "Bob")  # another agent is shown the same resolution, and works on meanwhile
    assert other.returncode != 0 and "Resolve them in %s" % there in other.stderr
    p8(a, "claim", "orders", "--agent", "Bob")
    put(a, "orders", "Bob", {"demo/orders/_impl/__init__.py": '"""Orders."""\n'})
    p8(a, "commit", "orders", "--agent", "Bob", "-m", "orders: begun")
    tip = head(a).strip()
    again = run(a, "follow", "--agent", "Ada")
    assert again.returncode != 0 and "to resolve there: %s" % WORDS in again.stdout and head(a).strip() == tip
    write(there, WORDS, "from demo.orders._impl import nothing\n")  # what is resolved wrongly is verified, and does not land
    failed = run(a, "follow", "--agent", "Ada")
    assert failed.returncode != 0 and "nothing was moved" in failed.stderr and "then: p8 follow --agent Ada" in failed.stderr, failed.stdout + failed.stderr
    assert head(a).strip() == tip and status(a) == ""
    write(there, WORDS, 'WORDS = ["one", "theirs", "ours"]\n')
    out = p8(a, "follow", "--agent", "Ada")
    assert "3 local commits replayed on top" in out and "the replayed content is verified" in out
    assert open(os.path.join(a, WORDS)).read() == 'WORDS = ["one", "theirs", "ours"]\n' and status(a) == ""
    assert said(a, "log", "-4", "--format=%s").splitlines() == ["orders: begun", "store: a word of ours", "store: more", "store: a word of theirs"]
    assert said(a, "log", "-1", "--format=%an %ae %at %B", "HEAD~1") == was
    assert "kept at refs/p8/kept/%s" % tip[:12] in out and said(a, "rev-parse", "refs/p8/kept/" + tip[:12]).strip() == tip  # TXN-27
    assert not os.path.exists(there) and "resolve" not in said(a, "worktree", "list")


def a_resolution_left_alone(tmp_path: Path) -> None:
    """TXN-26: a file changed here and removed there carries no marks, so it is named and waits for a decision; and a trunk that moved again is met from the resolution made before, which is kept."""
    a, two = two_clones(tmp_path)
    lands(two, WORDS, None, "store: no words")
    write(a, WORDS, 'WORDS = ["one", "ours"]\n')
    git(a, "commit", "-q", "-am", "store: a word of ours")
    mine = head(a).strip()
    there, note = space(a, mine), os.path.join(space(a, mine), ".p8-undecided")
    assert run(a, "follow", "--agent", "Ada").returncode != 0 and WORDS in open(note).read()
    assert ".p8-undecided" in run(a, "follow", "--agent", "Ada").stdout  # she decided nothing yet
    os.remove(note)
    write(a, NOTE, "NOTE = 1\n")
    lands(two, NOTE, "NOTE = 2\n", "store: a note")
    r = run(a, "follow", "--agent", "Bob")  # resolved, and stopped by a file in the way: the resolution waits
    assert r.returncode != 0 and "%s: the shared folder holds a version that is not committed" % NOTE in r.stdout
    lands(two, WORDS, 'WORDS = ["again"]\n', "store: words again")
    r = run(a, "follow", "--agent", "Bob")
    assert r.returncode != 0 and "What stood there is kept at refs/p8/kept/" in r.stdout and "<<<<<<<" in open(os.path.join(there, WORDS)).read()
    write(there, WORDS, 'WORDS = ["again", "ours"]\n')
    os.remove(os.path.join(a, NOTE))
    p8(a, "follow", "--agent", "Bob")
    assert open(os.path.join(a, WORDS)).read() == 'WORDS = ["again", "ours"]\n' and status(a) == ""


def a_rebased_pull_request(tmp_path: Path) -> None:
    """STORY-6: after a pull request lands by rebase, the workspace follows main without touching a working file.
    With TXN-7, p8 pr delivers the newest verified commit on main, and commits made since wait on top for the next round."""
    a, origin, host = designed(tmp_path, origin=True), str(tmp_path / "origin.git"), str(tmp_path / "host")

    def change(text: str, msg: str) -> None:
        with open(os.path.join(a, "README.md"), "a") as f:
            f.write(text)
        git(a, "commit", "-q", "-am", msg)

    change("one\n", "first"); change("two\n", "second")
    p8(a, "verify")
    change("three\n", "later, not yet delivered")  # TXN-7: main moved on after the verification, and the verified commit is still delivered
    assert "1 later commits wait for the next round" in p8(a, "pr", "work", "--title", "ADR: work", "--body", adr(tmp_path))
    with open(os.path.join(a, "unfinished.txt"), "w") as f:
        f.write("another agent's half-built file\n")
    # the host lands the pull request by rebase: the same changes as new commits with a new committer
    git(str(tmp_path), "clone", "-q", origin, host)
    subprocess.run(["git", "-c", "user.name=host", "-c", "user.email=host@x", "pull", "-q", "--rebase", "origin", "pr/work"], cwd=host, check=True, capture_output=True)
    subprocess.run(["git", "-c", "user.name=host", "-c", "user.email=host@x", "commit", "-q", "--amend", "--no-edit", "--reset-author"], cwd=host, check=True, capture_output=True)
    subprocess.run(["git", "push", "-q", "--no-verify", "origin", "main"], cwd=host, check=True, capture_output=True)
    assert "1 local commits replayed" in p8(a, "follow")
    log = subprocess.run(["git", "log", "--format=%s"], cwd=a, capture_output=True, text=True).stdout.split("\n")
    assert log[:3] == ["later, not yet delivered", "second", "first"]
    body = subprocess.run(["git", "log", "-1", "--format=%B", "HEAD~1"], cwd=a, capture_output=True, text=True).stdout
    assert "Decision: work" in body and "## Alternatives rejected" in body  # the decision is in Git, on the last commit
    assert subprocess.run(["git", "merge-base", "--is-ancestor", "origin/main", "HEAD"], cwd=a).returncode == 0
    assert status(a).strip() == "?? unfinished.txt"
    # TXN-10: both teams cut a card before either delivers, which writes one place in the schematic twice, and both cards are kept
    p8(a, "cut", "ours", "--module", "store", "--title", "Ours", "--surface", "store", "--agent", "Ada")
    p8(host, "cut", "theirs", "--module", "store", "--title", "Theirs", "--surface", "store", "--agent", "Bo")
    for where in (a, host):  # CUT-5: each cut takes out the card that was done, and it stays out
        schematic(where, lambda s: s["cards"].pop(0)); git(where, "commit", "-q", "-a", "--amend", "--no-edit")
    subprocess.run(["git", "push", "-q", "--no-verify", "origin", "main"], cwd=host, check=True, capture_output=True)
    assert "2 local commits replayed" in p8(a, "follow")
    with open(os.path.join(a, ".p8", "schematic.json")) as f:
        assert [c["id"] for c in json.load(f)["cards"]] == ["theirs", "ours"]
    assert status(a).strip() == "?? unfinished.txt"


def a_verification_that_stands(tmp_path: Path) -> None:
    """DONE-5: a card whose commit a follow replayed, meeting nothing that landed, closes on the verification its commit had.
    TXN-38: p8 follow passes on each line p8b prints as it comes: a test the replay owes finds the line said before verifying already out."""
    a, two = two_clones(tmp_path)
    heard = str(tmp_path / "heard.txt")
    write(a, "tests/store/test_heard.py", "# covers: app\nimport os\n\n\ndef test_heard() -> None:\n    assert not os.path.exists(%r) or "
          "'verifying it before the trunk moves' in open(%r).read()\n" % (heard, heard))
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "store: what a follow said so far")
    p8(a, "cut", "wire", "--module", "app", "--title", "Wire it", "--surface", "app", "--agent", "Ada"); p8(a, "claim", "wire", "--agent", "Ada")
    git(a, "push", "-q", "--no-verify", "origin", "main")  # the cut is on origin, so only the card's commit is replayed
    put(a, "wire", "Ada", {"demo/app.py": open(os.path.join(a, "demo", "app.py")).read() + "WIRED = True\n"})
    p8(a, "commit", "wire", "--agent", "Ada", "-m", "app: wired")
    lands(two, "README.md", "landed meanwhile\n", "readme: theirs")
    with open(heard, "w") as out:  # its own process, as an agent runs it, printing to a file the replay's test reads
        subprocess.run([sys.executable, "-B", P8, "follow"], cwd=a, stdout=out, stderr=subprocess.STDOUT, env=ENV, check=True)
    assert "1 local commits replayed" in open(heard).read()
    p8(a, "done", "wire", "--agent", "Ada")
    assert '"secs": 0.0}' in p8(a, "hear", "--kind", "test", "--last", "1")


def a_replay_that_fails(tmp_path: Path) -> None:
    """TXN-34: a replay without a conflict that fails its verification prints the failure and moves nothing, and a commit that fixes it lands with it."""
    a, two = two_clones(tmp_path)
    middle = "".join("# line %d\n" % n for n in range(20))
    lands(two, WORDS, middle, "store: lines")
    p8(a, "follow")
    write(a, WORDS, middle + "# ours\n" * 150)
    git(a, "commit", "-q", "-am", "store: ours\n\nCard: store\nAgent: Ada")
    mine, was = head(a).strip(), said(a, "log", "-1", "--format=%an %ae %at %B")
    lands(two, WORDS, "# theirs\n" * 150 + middle, "store: theirs")  # each is inside the cap of a file, and both are not
    r = run(a, "open", "store", WORDS, "--agent", "Ada")
    assert r.returncode != 0 and "lines, the cap is 300" in r.stdout and head(a).strip() == mine and status(a) == "", r.stdout + r.stderr
    assert "nothing was moved" in r.stderr and r.stderr.strip().endswith("then: p8 follow --agent Ada") and not os.path.exists(space(a, mine)), r.stderr
    write(a, WORDS, middle + "# ours\n")
    git(a, "commit", "-q", "-am", "store: fewer of ours\n\nCard: store\nAgent: Ada")
    fixed = head(a).strip()
    assert "2 local commits replayed on top" in p8(a, "follow", "--agent", "Ada")
    assert open(os.path.join(a, WORDS)).read() == "# theirs\n" * 150 + middle + "# ours\n" and status(a) == ""
    assert said(a, "log", "-1", "--format=%an %ae %at %B", "HEAD~1") == was
    assert said(a, "rev-parse", "refs/p8/kept/" + fixed[:12]).strip() == fixed

def test_a_clone_follows_the_trunk(tmp_path: Path) -> None:
    """STORY-6: the workspace follows main after a pull request lands, and TXN-26, TXN-27 and TXN-34: a local commit that disagrees with main, or fails on top of it, never shuts it out. With DONE-5, a card closes on the verification a replay of its commit kept.
    Each independent scenario uses its own project; further replay cases live in test_replay_story.py."""
    for part in (a_rebased_pull_request, a_disagreement):
        (tmp_path / part.__name__).mkdir()
        part(tmp_path / part.__name__)

    quiet_on_another_clone(tmp_path)
