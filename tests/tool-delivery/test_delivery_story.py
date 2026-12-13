# covers: tool-delivery, tool-claim, tool-settings
"""Stories of the delivery module: pull requests as decisions, tracing a break, and following main."""
import json, os, subprocess, sys

from story_kit import adr, designed, ENV, git, P8, p8, put, run, schematic, status


def test_settings_are_enforced(tmp_path):
    """STORY-4: a setting is a choice the team makes and the tool enforces, starting with pull requests.
    With VFY-5: a story is owed by the modules its first line says it proves, and may not name one it never calls.
    With VFY-6: a story that declares the owner of a command runs that program whole, so a change to any module the owner reaches owes it.
    With VFY-7: a commit fails when one test file cost more processor seconds than testing.story_budget_secs, and names it.
    With VFY-4: under verify.mode surface a commit runs only the tests of the modules it touched, a delivery those of their users one arrow away too, and none twice on the same content.
    With VFY-9: a delivery owes the users' stories only of the modules whose face the change moved."""
    a = designed(tmp_path, origin=True)  # the first push creates main and is allowed
    assert "delivery.pull_requests = true" in p8(a, "settings")
    before = subprocess.run(["git", "ls-remote", "origin"], cwd=a, capture_output=True, text=True).stdout
    refused = run(a, "pr", "pr/more", "--title", "ADR: more", "--body", str(tmp_path / "absent.md"))
    assert refused.returncode != 0 and "bare pull request name" in refused.stderr
    assert "Nothing was delivered" in refused.stderr  # refused before opening the body or looking for verified work
    assert subprocess.run(["git", "ls-remote", "origin"], cwd=a, capture_output=True, text=True).stdout == before
    assert subprocess.run(["git", "show-ref", "--verify", "refs/heads/pr/pr/more"], cwd=a, capture_output=True).returncode != 0
    with open(os.path.join(a, "README.md"), "a") as f:
        f.write("more\n")
    git(a, "commit", "-q", "-am", "more")
    r = subprocess.run(["git", "push", "origin", "main"], cwd=a, capture_output=True, text=True)
    assert r.returncode != 0 and "pull request" in r.stderr
    pr = ("pr", "more", "--title", "ADR: more", "--body")
    assert "Consequences" in run(a, *pr, adr(tmp_path, "")).stderr  # a section left empty
    assert "not been verified" in run(a, *pr, adr(tmp_path)).stderr
    assert "1 test files run: 1 passed" in p8(a, "verify")  # VFY-4: the README is the project module's, so its test is owed
    impl = os.path.join(a, "demo", "store", "_impl", "__init__.py")
    os.makedirs(os.path.dirname(impl))
    with open(impl, "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "store: build")
    assert "1 test files run: 1 passed in" in p8(a, "verify")  # store's test runs, the project's stood on the same content
    assert "0 test files run, 2 passed before on the same content, owed by project, store" in p8(a, "verify")
    out = p8(a, *pr, adr(tmp_path))
    assert "delivery verified" in out and "0 test files run, 2 passed before on the same content" in out
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.surface import decide; "  # VFY-4: a commit owes its own modules, a delivery their users too; one test's pass never stands for another's
           "s = {'modules': [{'id': 'a', 'homes': ['a', 'tests/a']}, {'id': 'b', 'homes': ['b', 'tests/b']}, {'id': 'c', 'homes': ['c', 'tests/c']}], 'arrows': [['a', 'b'], ['b', 'a']]}; "
           "f = {'a/x.py': '1', 'b/y.py': '2', 'c/z.py': '5', 'tests/a/test_a.py': '3', 'tests/b/test_b.py': '4', 'tests/c/test_c.py': '6'}; w = {'tests/c/test_c.py': {'c', 'b'}}; "
           "p = decide('surface', 'commit', ['a/x.py'], f, s, {}, w); d = decide('surface', 'delivery', ['a/x.py'], f, s, {}, w); "
           "q = decide('surface', 'commit', ['b/y.py'], f, s, {p.keys['tests/a/test_a.py']: 'ok'}, w); print(p.tests, d.tests, q.tests, q.known)" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV)
    # VFY-5: a story that declares b on its first line is owed by a commit to b and by a delivery of a, b's user, and not by a commit to a
    assert said.stdout.strip() == "['tests/a/test_a.py'] ['tests/a/test_a.py', 'tests/b/test_b.py', 'tests/c/test_c.py'] ['tests/b/test_b.py', 'tests/c/test_c.py'] []", said.stdout + said.stderr
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.surface import decide; from p8lib.delivery.interface import faces; "  # VFY-9: behind an unchanged face a delivery owes no user's story
           "s = {'modules': [{'id': 'a', 'homes': ['a', 'tests/a']}, {'id': 'b', 'homes': ['b', 'tests/b']}], 'arrows': [['b', 'a']]}; "
           "f = {'a/x.py': '1', 'b/y.py': '2', 'tests/a/test_a.py': '3', 'tests/b/test_b.py': '4'}; "
           "t = {'base': 'def f(x):\\n    return 1\\n', 'body': 'def f(x):\\n    return 2\\n', 'args': 'def f(x, y):\\n    return 1\\n'}; "
           "seen = [faces(['a/x.py'], {'a/x.py': 'a'}, lambda p, side: t['base'] if side == 'base' else t[k], set(f)) for k in ('body', 'args')]; "
           "print(seen, decide('surface', 'delivery', ['a/x.py'], f, s, {}, {}, seen[0]).tests, decide('surface', 'delivery', ['a/x.py'], f, s, {}, {}, seen[1]).tests)" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV)
    assert said.stdout.strip() == "[set(), {'a'}] ['tests/a/test_a.py'] ['tests/a/test_a.py', 'tests/b/test_b.py']", said.stdout + said.stderr
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.surface import decide; "  # VFY-6: a story that runs a command whole is owed by every module its owner reaches
           "s = {'modules': [{'id': m, 'homes': [m, 'tests/' + m]} for m in 'cde'], 'arrows': [['c', 'd']], 'things': [{'id': 'command cx', 'owner': 'c'}]}; "
           "f = {'d/y.py': '1', 'e/z.py': '2', 'tests/e/test_e.py': '3', 'tests/d/test_d.py': '4'}; "
           "print(decide('surface', 'commit', ['d/y.py'], f, s, {}, {'tests/e/test_e.py': {'e', 'c'}}).tests, decide('surface', 'commit', ['d/y.py'], f, s, {}, {'tests/e/test_e.py': {'e'}}).tests)" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV)
    assert said.stdout.strip() == "['tests/d/test_d.py', 'tests/e/test_e.py'] ['tests/d/test_d.py']", said.stdout + said.stderr
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.verifying import costly; "  # VFY-7: a test file past testing.story_budget_secs is named with its seconds
           "print(costly({'tests/a/test_a.py': {'secs': 16.5}, 'tests/b/test_b.py': {'secs': 3.0}, 'tests/c/test_c.py': {}}, 15))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout
    assert "tests/a/test_a.py: 16.5s of processor, past the 15s of testing.story_budget_secs" in said and "test_b" not in said and "test_c" not in said, said
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.check.stories import problems, traced; "  # VFY-5: a declared module the traced run never called into is named
           "s = {'modules': [{'id': 'b', 'homes': ['b']}, {'id': 'c', 'homes': ['c', 'tests/c']}], 'things': [{'id': 'command bx', 'owner': 'b'}]}; "
           "t = {'tests/c/test_c.py': '# covers: c, b\\nx'}; ran = lambda r: problems(traced({'tests/c/test_c.py': r}, t, s), t, s); "
           "print(ran({'files': ['c/z.py'], 'programs': []})); print(ran({'files': ['c/z.py'], 'programs': ['bx']}), ran({'files': ['b/y.py', 'd/w.py'], 'programs': []}))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()
    assert said[0].startswith("['tests/c/test_c.py: declares b on its first line") and said[1] == "[] []", said
    assert "pushed pr/more" in out and "/compare/" not in out and "git checkout -B landing origin/pr/more" in out  # BLD-14: a bare origin has no page
    # BLD-12: a commit over the budget answers for what it adds. Inside it, over it like the trunk, much slower than the trunk, and nothing to compare with
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.budget import weighed as w; "
           "print(w(59, 60, lambda: 1 / 0)); print(*w(65, 60, lambda: 61.0)); print(*w(90, 60, lambda: 61.0)); print(*w(65, 60, lambda: None))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()
    assert said[0] == "(None, None)" and said[1].startswith("None ") and "not refused" in said[1]
    assert "took 90s" in said[2] and "it took 61s, and the budget is 60s" in said[2] and said[2].endswith("None")
    assert "took 65s" in said[3] and said[3].endswith("None")
    # BLD-13: the same work on a busy machine, where the fixed job slows down too, a third more work there, and a cost an older p8 kept without that job
    ask = ("import sys; sys.path.insert(0, %r); import p8lib.delivery as p, p8lib.delivery.verifying as d, p8lib.delivery.budget as b; b.reference = lambda: 1.3; "
           "d.clean_copy_verdict = lambda head: d.Verdict(None, '', 118.0, '', 90); "
           "judged = lambda secs: print(d.in_budget(d.Verdict(None, '', secs, '', 90), 'HEAD', 1.3).failure); "
           "b.keep_cost(b.Cost(91.0, 1.0, 1.0)); judged(124.0); judged(161.0); b.keep_cost(b.Cost(91.0)); judged(124.0); b.keep_cost(b.Cost(91.0)); judged(161.0); "
           "print(*{p.next_step(u, 'pr/x') for u in ('git@github.com:o/r.git', 'https://github.com/o/r', 'ssh://git@github.com/o/r.git')})" % os.path.dirname(P8))
    said = [l for l in subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines() if "not refused" not in l]
    assert said[0] == "None" and "took 124s" in said[1] and "it took 95s" in said[1] and "itself took 161s" in said[1]
    assert said[2] == "None" and "Before this commit it took 118s" in said[3]  # the parent is run again, beside the same work
    assert said[4] == "open: https://github.com/o/r/compare/main...pr/x?expand=1"
    p8(a, "set", "testing.local_budget_secs", "0", ok=False)  # a budget is a positive whole number
    p8(a, "set", "testing.mode", "sometimes", ok=False)  # not one of the choices
    assert 'testing.mode = "after-interfaces"' in p8(a, "settings")  # a refused value never reached the file
    p8(a, "set", "delivery.pull_requests", "false")
    git(a, "commit", "-q", "-am", "settings")
    git(a, "push", "-q", "origin", "main")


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
