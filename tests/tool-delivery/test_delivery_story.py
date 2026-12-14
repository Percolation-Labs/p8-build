# covers: tool-delivery, tool-claim, tool-settings
"""Stories of the delivery module: pull requests as decisions, tracing a break, and following main."""
import json, os, subprocess, sys

from story_kit import adr, designed, ENV, git, P8, p8, put, run, schematic, status


def test_settings_are_enforced(tmp_path):
    """STORY-4: a setting is a choice the team makes and the tool enforces, starting with pull requests.
    With VFY-5: a story is owed by the modules its first line says it proves, and may not name one it never calls.
    With VFY-6: a story that declares the owner of a command runs that program whole, so a change to any module the owner reaches owes it.
    With VFY-7: a commit fails when one test file cost more processor seconds than testing.story_budget_secs, and names it.
    With BLD-21: testing.local_budget_secs weighs a commit's own run; a delivery, which owes its whole backlog's tests, is weighed story by story only.
    With BLD-22: a commit over the budget is weighed against what the same owed stories cost before it, and a refusal names each story that grew.
    With VFY-4: under verify.mode surface a commit runs only the tests of the modules it touched, a delivery those of their users one arrow away too, and none twice on the same content.
    With VFY-16: a verdict from a newer tool is read, and a field this tool does not know is passed over.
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
    assert "--body takes the file" in run(a, *pr, "## Context\n" + "words " * 99).stderr  # the text itself, where its file is meant
    ask = "import sys; sys.path.insert(0, %r); from p8lib.delivery.verifying import verdict_of; " % os.path.dirname(P8)  # VFY-16: from a newer tool
    ask += "print(verdict_of('{\"failure\": null, \"detail\": \"\", \"secs\": 2.5, \"summary\": \"28 passed\", \"of_a_newer_p8\": 1}').summary)"
    assert subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout == "28 passed\n"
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
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.budget import Baseline as B, weighed as w; "
           "print(w(59, 60, lambda: 1 / 0)); print(*w(65, 60, lambda: B(65.0, 61.0, []))); print(*w(90, 60, lambda: B(90.0, 61.0, ['t.py: 90.0s, was 61.0s']))); "
           "print(*w(65, 60, lambda: None))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()
    assert said[0] == "(None, None)" and said[1].startswith("None ") and "not refused" in said[1]
    assert "took 90s" in said[2] and "owed took 90s, and 61s before this commit" in said[2] and "budget of 60s" in said[2], said
    assert said[3].strip() == "t.py: 90.0s, was 61.0s None" and "took 65s" in said[4] and said[4].endswith("None"), said
    # BLD-13: the same work on a busy machine, where the fixed job slows down too, and a third more work there. A run not traced story by story is weighed whole against the same tests on the parent
    ask = ("import sys; sys.path.insert(0, %r); import p8lib.delivery as p, p8lib.delivery.verifying as d, p8lib.delivery.budget as b; b.reference = lambda: 1.3; "
           "d.clean_copy_verdict = lambda *a: d.Verdict(None, '', 118.0, '', 90); "
           "judged = lambda secs: print(d.in_budget(d.Verdict(None, '', secs, '', 90), 'HEAD', 1.3).failure); "
           "b.keep_cost(b.Cost(91.0, 1.0, 1.0)); judged(124.0); judged(161.0); "
           "print(*{p.next_step(u, 'pr/x') for u in ('git@github.com:o/r.git', 'https://github.com/o/r', 'ssh://git@github.com/o/r.git')}); "
           "d.whole_before = lambda *a: b.Baseline(140.0, 12.0, []); w = d.Verdict(None, '', 161.0, '', 90); "  # BLD-21: a run far over a 12 s trunk refuses a commit, not a delivery
           "print(d.weighed_for('delivery', w, 'HEAD', 1.0).failure); print(d.weighed_for('commit', w, 'HEAD', 1.0).failure)" % os.path.dirname(P8))
    said = [l for l in subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines() if "not refused" not in l and l.strip()]
    assert said[0] == "None" and "took 124s" in said[1] and "owed took 124s, and 91s before" in said[1], said
    assert "itself took 161s" in said[1] and said[2] == "open: https://github.com/o/r/compare/main...pr/x?expand=1", said
    assert said[-2] == "None" and "and 12s before this commit" in said[-1], said  # a delivery's backlog is weighed story by story
    # BLD-22: the reference is what the same owed stories cost before, each kept here as it last stood; the parent runs only stories never seen here,
    # an unchanged owed set passes, and a story made twice as slow is refused by name
    ask = ("import sys; sys.path.insert(0, %r); import p8lib.delivery.verifying as d, p8lib.delivery.budget as b; b.reference = lambda: 1.0; d.in_tree = lambda c, t: t != 'tests/n.py'; "
           "d.clean_copy_verdict = lambda head, tests=None: (print('parent ran', tests), d.Verdict(None, '', 60.0, '', 90, costs={'tests/c.py': 60.0}))[1]; "
           "judged = lambda costs: print(d.in_budget(d.Verdict(None, '', sum(costs.values()) + 5, '', 90, costs=costs), 'HEAD', 1.0).failure); "
           "b.keep_cost(b.Cost(1.0, 1.0, 1.0, {'tests/a.py': 50.0, 'tests/b.py': 50.0})); judged({'tests/a.py': 50.0, 'tests/b.py': 52.0}); "
           "judged({'tests/a.py': 100.0, 'tests/b.py': 50.0}); judged({'tests/a.py': 50.0, 'tests/c.py': 62.0}); judged({'tests/a.py': 50.0, 'tests/n.py': 60.0}); "
           "print(sorted(b.cost_here().files.items()))" % os.path.dirname(P8))
    said = [l for l in subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines() if "not refused" not in l and l.strip()]
    assert said[0] == "None" and "owed took 150s, and 102s before" in said[1] and said[2].strip() == "tests/a.py: 100.0s, was 50.0s", said
    assert "tests/b.py" not in "".join(said[1:3]) and said[3] == "parent ran ['tests/c.py']" and said[4] == "None", said
    assert "tests/n.py: 60.0s, was 0.0s" in said[6] and "parent ran" not in said[5], said  # a story the parent lacks is new, and costs what it adds
    assert said[7] == "[('tests/a.py', 50.0), ('tests/b.py', 52.0), ('tests/c.py', 62.0)]", said  # each story keeps its newest cost that stood
    p8(a, "set", "testing.local_budget_secs", "0", ok=False)  # a budget is a positive whole number
    p8(a, "set", "testing.mode", "sometimes", ok=False)  # not one of the choices
    assert 'testing.mode = "after-interfaces"' in p8(a, "settings")  # a refused value never reached the file
    p8(a, "set", "delivery.pull_requests", "false")
    git(a, "commit", "-q", "-am", "settings")
    git(a, "push", "-q", "origin", "main")
