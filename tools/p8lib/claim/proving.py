"""What proves a card's work before it closes: its module's tests, or the verification the trunk already has."""
from __future__ import annotations

import os, subprocess, sys, tempfile, time

from p8lib.gitio import PREFIX, ROOT, commit_at, git, tree_of
from p8lib.record import events

def run_tests(target: str, where: str = ROOT) -> tuple[int, float, str]:
    """Run pytest on a target in the project, or in a copy of it: its status, the seconds it took and what it printed."""
    t0 = time.time()
    r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "-x", "-p", "no:cacheprovider", target], cwd=where, capture_output=True, text=True)
    return r.returncode, round(time.time() - t0, 2), (r.stdout + r.stderr)

def verified_already(module: str) -> str | None:
    """What the verification of the trunk as it stands printed last, when it settles a module with no tests of its own.
    Such a module is judged by all the project's tests, which is what p8 commit has just run on the same tree, so a
    second run could only say it again. A run that skipped a test or ran none settles nothing."""
    if git("ls-tree", "HEAD", "tests/" + module).stdout.strip():
        return None
    tree = tree_of(commit_at("HEAD"))
    said = next((e.get("summary", "") for e in reversed(events()) if e["kind"] == "verified" and e.get("tree") == tree), "")
    return said if "passed" in said and "skipped" not in said else None

def committed_tests(module: str) -> tuple[int, float, str]:
    """Run a module's contract tests on the committed work: in a spare checkout of the last commit, as p8 commit
    judges, so no unfinished file that lies in the shared folder takes part. A module with no tests of its own is
    judged by all of them."""
    work = tempfile.mkdtemp(prefix="p8-done-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, commit_at("HEAD"))
    try:
        where = os.path.join(work, PREFIX)
        return run_tests("tests/" + module if os.path.isdir(os.path.join(where, "tests", module)) else "tests", where)
    finally:
        git("worktree", "remove", "--force", work, check=False)
