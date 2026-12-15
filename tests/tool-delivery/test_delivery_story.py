# covers: tool-delivery, tool-claim, tool-settings
"""Stories of the delivery module: pull requests as decisions, tracing a break, and following main."""
import json, os, subprocess, sys

from story_kit import adr, designed, ENV, git, P8, p8, put, run, schematic, status


def test_settings_are_enforced(tmp_path):
    """STORY-4: a setting is a choice the team makes and the tool enforces, starting with pull requests.
    With VFY-22: a story is owed by the modules its first line says it proves.
    With VFY-6: a story that declares the owner of a command runs that program whole, so a change to any module the owner reaches owes it.
    With VFY-19: a commit fails when one test file cost more than 20 processor seconds, and names it.
    With VFY-20: a commit runs only the tests of the modules it touched, a delivery those of their users one arrow away too, and none twice on the same content.
    With VFY-16: a verdict from a newer tool is read, and a field this tool does not know is passed over.
    With VFY-21: a delivery owes the users' stories only of the modules whose face the change moved: any file but a note, and an .ml kept with its .mli."""
    a = designed(tmp_path, origin=True)  # the first push creates main and is allowed
    assert "delivery.pull_requests = true" in p8(a, "settings")
    before = subprocess.run(["git", "ls-remote", "origin"], cwd=a, capture_output=True, text=True).stdout
    refused = run(a, "pr", "more", "--title", "more", "--body", str(tmp_path / "absent.md"))
    assert refused.returncode != 0 and "starts with 'ADR: '" in refused.stderr  # refused before opening the body or looking for verified work
    assert subprocess.run(["git", "ls-remote", "origin"], cwd=a, capture_output=True, text=True).stdout == before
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
    assert "1 test files run: 1 passed" in p8(a, "verify")  # VFY-20: the README is the project module's, so its test is owed
    impl = os.path.join(a, "demo", "store", "_impl", "__init__.py")
    os.makedirs(os.path.dirname(impl))
    with open(impl, "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "store: build")
    assert "1 test files run: 1 passed in" in p8(a, "verify")  # store's test runs, the project's stood on the same content
    assert "0 test files run, 2 passed before on the same content, owed by project, store" in p8(a, "verify")
    out = p8(a, *pr, adr(tmp_path))
    assert "delivery verified" not in out  # what the trunk build runs on the delivered work is not run again
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.surface import decide; "  # VFY-20: a commit owes its own modules, a delivery their users too; one test's pass never stands for another's
           "s = {'modules': [{'id': 'a', 'homes': ['a', 'tests/a']}, {'id': 'b', 'homes': ['b', 'tests/b']}, {'id': 'c', 'homes': ['c', 'tests/c']}], 'arrows': [['a', 'b'], ['b', 'a']]}; "
           "f = {'a/x.py': '1', 'b/y.py': '2', 'c/z.py': '5', 'tests/a/test_a.py': '3', 'tests/b/test_b.py': '4', 'tests/c/test_c.py': '6'}; w = {'tests/c/test_c.py': {'c', 'b'}}; "
           "p = decide('commit', ['a/x.py'], f, s, {}, w); d = decide('delivery', ['a/x.py'], f, s, {}, w); "
           "q = decide('commit', ['b/y.py'], f, s, {p.keys['tests/a/test_a.py']: 'ok'}, w); print(p.tests, d.tests, q.tests, q.known)" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV)
    # VFY-22: a story that declares b on its first line is owed by a commit to b and by a delivery of a, b's user, and not by a commit to a
    assert said.stdout.strip() == "['tests/a/test_a.py'] ['tests/a/test_a.py', 'tests/b/test_b.py', 'tests/c/test_c.py'] ['tests/b/test_b.py', 'tests/c/test_c.py'] []", said.stdout + said.stderr
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.surface import decide, moved_faces; "  # VFY-21: behind an unchanged face a delivery owes no user's story
           "s = {'modules': [{'id': 'a', 'homes': ['a', 'tests/a']}, {'id': 'b', 'homes': ['b', 'tests/b']}], 'arrows': [['b', 'a']]}; "
           "f = {'a/x.py': '1', 'a/n.md': '5', 'a/m.ml': '6', 'a/m.mli': '7', 'tests/a/test_a.py': '3', 'tests/b/test_b.py': '4'}; "
           "seen = [moved_faces(c, f, f, s) for c in (['a/n.md', 'a/m.ml'], ['a/x.py'], ['a/m.mli'])]; "
           "print(seen, decide('delivery', ['a/n.md'], f, s, {}, {}, seen[0]).tests, decide('delivery', ['a/x.py'], f, s, {}, {}, seen[1]).tests)" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV)
    assert said.stdout.strip() == "[set(), {'a'}, {'a'}] ['tests/a/test_a.py'] ['tests/a/test_a.py', 'tests/b/test_b.py']", said.stdout + said.stderr
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.surface import decide; "  # VFY-6: a story that runs a command whole is owed by every module its owner reaches
           "s = {'modules': [{'id': m, 'homes': [m, 'tests/' + m]} for m in 'cde'], 'arrows': [['c', 'd']], 'things': [{'id': 'command cx', 'owner': 'c'}]}; "
           "f = {'d/y.py': '1', 'e/z.py': '2', 'tests/e/test_e.py': '3', 'tests/d/test_d.py': '4'}; "
           "print(decide('commit', ['d/y.py'], f, s, {}, {'tests/e/test_e.py': {'e', 'c'}}).tests, decide('commit', ['d/y.py'], f, s, {}, {'tests/e/test_e.py': {'e'}}).tests)" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV)
    assert said.stdout.strip() == "['tests/d/test_d.py', 'tests/e/test_e.py'] ['tests/d/test_d.py']", said.stdout + said.stderr
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.delivery.verifying import costly; "  # VFY-19: a test file past its seconds is named with them
           "print(costly({'tests/a/test_a.py': {'secs': 16.5}, 'tests/b/test_b.py': {'secs': 3.0}, 'tests/c/test_c.py': {}}, 15))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask], cwd=a, capture_output=True, text=True, env=ENV).stdout
    assert "tests/a/test_a.py: 16.5s of processor, past the 15s a story may cost" in said and "test_b" not in said and "test_c" not in said, said
    assert "pushed pr/more" in out and "/compare/" not in out and "git checkout -B landing origin/pr/more" in out  # BLD-14: a bare origin has no page
    p8(a, "set", "flow.card_minutes", "0", ok=False)  # a number of minutes is a positive whole number
    p8(a, "set", "delivery.pull_requests", "sometimes", ok=False)  # not one of the choices
    told = p8(a, "settings")
    assert "delivery.pull_requests = true" in told and "verify." not in told and "local_budget" not in told  # a refused value never reached the file
    p8(a, "set", "delivery.pull_requests", "false")
    git(a, "commit", "-q", "-am", "settings")
    git(a, "push", "-q", "origin", "main")
