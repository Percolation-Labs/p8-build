# covers: tool-delivery, tool-claim, tool-settings
"""The story of a break after a commit, traced to its commit.
Split from test_delivery_story.py, so each file stays inside the seconds a story may cost."""
import os, subprocess, sys

from story_kit import designed, ENV, git, P8, p8, put, run


def test_a_break_is_traced_to_its_commit(tmp_path, monkeypatch):
    """STORY-5: when the tests break, the tool names the commit, the card and the agent that broke them.
    BLD-16: a commit that meets a trunk that is red already is told so. P8-13 and P8-14: and when it cannot prove which commit broke them, it says why and names nobody.
    VFY-17: a commit refused on a red trunk traces the break from origin's trunk, as last fetched, and records it."""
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
    git(a, "update-ref", "refs/remotes/origin/main", "HEAD~2")  # the trunk as origin last showed it, with no break in it yet
    for body, msg in (("build = 1\n", "store: a break forced in\nClause: STO-9: no blank line before this"), ("build = 1\n\n\nZ = 3\n", "store: innocent")):
        put(a, "store", "Ada", {impl: body})
        with open(os.path.join(a, "stray.txt"), "w") as f:
            f.write("a file of no module\n")
        said = run(a, "commit", "store", "--agent", "Ada", "-m", msg, "--leave-unowned", *(["--no-verify"] if "forced" in msg else []))
        assert "left 1 files for other cards" in said.stdout and "stray.txt" not in said.stdout  # COM-1: one line for all that is left
    assert said.returncode == 5 and "the trunk was already red" in said.stdout and "your work is not what broke it" in said.stdout  # BLD-16
    assert "tracing the red trunk" in said.stdout and '"card": "store"' in p8(a, "hear", "--kind", "break_found", "--last", "1")  # VFY-17
    ask = "import sys; sys.path.insert(0, %r); from p8lib.delivery.blame import red_before; from p8lib.delivery.verifying import Verdict; " % os.path.dirname(P8)
    ask += "print(*red_before('HEAD', Verdict('p8: dune is not here, so nothing ran', '', 0.0, '')))"  # BLD-23: a machine that cannot judge blames nobody
    blamed = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout
    assert "nothing was judged" in blamed and "already red" not in blamed
    assert "p8 find-break" in said.stdout and "Fix them" not in said.stdout + said.stderr
    log = subprocess.run(["git", "log", "-1", "--format=%s|%b"], cwd=a, capture_output=True, text=True).stdout
    assert log.startswith("store: a break forced in|Clause: STO-9")  # refused, so the break is still the last commit, and COM-2: its subject is one line
