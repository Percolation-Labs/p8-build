# covers: tool-delivery, tool-claim, tool-settings
"""Stories of the delivery module: pull requests as decisions, tracing a break, and following main."""
import json, os, subprocess, sys

from story_kit import adr, designed, ENV, git, P8, p8, put, run, schematic, status


def test_settings_are_enforced(tmp_path):
    """STORY-4: a setting is a choice the team makes and the tool enforces, starting with pull requests.
    With VFY-20: a commit runs only the tests of the modules it touched, a delivery those of their users one arrow away too, and none twice on the same content."""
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
    assert "pushed pr/more" in out and "/compare/" not in out and "git checkout -B landing origin/pr/more" in out  # BLD-14: a bare origin has no page
    p8(a, "set", "flow.card_minutes", "0", ok=False)  # a number of minutes is a positive whole number
    p8(a, "set", "delivery.pull_requests", "sometimes", ok=False)  # not one of the choices
    told = p8(a, "settings")
    assert "delivery.pull_requests = true" in told and "verify." not in told and "local_budget" not in told  # a refused value never reached the file
    p8(a, "set", "delivery.pull_requests", "false")
    git(a, "commit", "-q", "-am", "settings")
    git(a, "push", "-q", "origin", "main")
