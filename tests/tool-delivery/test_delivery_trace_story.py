# covers: tool-delivery, tool-claim, tool-settings
"""Stories of delivery after a commit: a break traced to its commit, and a workspace that follows a rebased pull request.
Split from test_delivery_story.py, so each file stays inside testing.story_budget_secs."""
import json, os, subprocess, sys

from story_kit import adr, designed, ENV, git, P8, p8, put, run, schematic, status


def test_a_break_is_traced_to_its_commit(tmp_path, monkeypatch):
    """STORY-5: when the tests break, the tool names the commit, the card and the agent that broke them.
    BLD-16: a commit that meets a trunk that is red already is told so. P8-13 and P8-14: and when it cannot prove which commit broke them, it says why and names nobody."""
    a = designed(tmp_path)
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "cut", "words", "--module", "project", "--title", "Words", "--surface", "project", "--agent", "Ada"); p8(a, "claim", "words", "--agent", "Ada")
    impl = "demo/store/_impl/__init__.py"
    for body, msg in (("def build() -> object:\n    return object()\n", "store: build"),
                      ("def build() -> object:\n    return object()\n\n\nX = 1\n", "store: harmless"),
                      ("def builder() -> object:\n    return object()\n", "store: renamed by mistake"),
                      ("def builder() -> object:\n    return object()\n\n\nY = 2\n", "store: later work")):
        put(a, "store", "Ada", {impl: body})  # the search needs the commits, and BLD-15 needs only the last one verified
        p8(a, "commit", "store", "--agent", "Ada", "-m", msg, *([] if msg == "store: later work" else ["--no-verify"]))
    assert '"card": "store"' in p8(a, "hear", "--kind", "verified", "--last", "1")  # BLD-15: not words, which she took last
    out = p8(a, "find-break", "--good", "HEAD~3")
    assert "store: renamed by mistake" in out and "Agent: Ada" in out and "Card: store" in out
    blind = os.path.join(str(tmp_path), "python3-without-pytest")  # -S hides site-packages, so pytest is not there
    with open(blind, "w") as f:
        f.write('#!/bin/sh\nexec %s -S "$@"\n' % sys.executable)
    os.chmod(blind, 0o755)
    monkeypatch.setattr(sys, "executable", blind)
    said = run(a, "find-break", "--good", "HEAD~3")  # P8-13: asked before a commit is checked out
    assert "has no pytest" in said.stderr and "Card:" not in said.stdout and said.returncode
    monkeypatch.undo()
    said = run(a, "find-break", "--good", "HEAD~1")  # P8-14: the commit given as good is the broken one
    assert "already fail at" in said.stderr and "Card:" not in said.stdout and said.returncode
    for body, msg in (("build = 1\n", "store: a break forced in\nClause: STO-9: no blank line before this"), ("build = 1\n\n\nZ = 3\n", "store: innocent")):
        put(a, "store", "Ada", {impl: body})
        with open(os.path.join(a, "stray.txt"), "w") as f:
            f.write("a file of no module\n")
        said = run(a, "commit", "store", "--agent", "Ada", "-m", msg, "--leave-unowned", *(["--no-verify"] if "forced" in msg else []))
        assert "left 1 files for other cards" in said.stdout and "stray.txt" not in said.stdout  # COM-1: one line for all that is left
    assert said.returncode == 5 and "the trunk was already red" in said.stdout and "your work is not what broke it" in said.stdout  # BLD-16
    ask = "import sys; sys.path.insert(0, %r); from p8lib.delivery.blame import red_before; from p8lib.delivery.verifying import Verdict; " % os.path.dirname(P8)
    ask += "print(*red_before('HEAD', Verdict('p8: dune is not here, so nothing ran', '', 0.0, '')))"  # BLD-23: a machine that cannot judge blames nobody
    blamed = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout
    assert "nothing was judged" in blamed and "already red" not in blamed
    assert "p8 find-break" in said.stdout and "Fix them" not in said.stdout + said.stderr
    log = subprocess.run(["git", "log", "-1", "--format=%s|%b"], cwd=a, capture_output=True, text=True).stdout
    assert log.startswith("store: a break forced in|Clause: STO-9")  # refused, so the break is still the last commit, and COM-2: its subject is one line


def test_the_workspace_follows_a_rebased_pull_request(tmp_path):
    """STORY-6: after a pull request lands by rebase, the workspace follows main without touching a working file.
    With TXN-7, p8 pr delivers the newest verified commit on main, and commits made since wait on top for the next round."""
    a, origin, host = designed(tmp_path, origin=True), str(tmp_path / "origin.git"), str(tmp_path / "host")

    def change(text, msg):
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
