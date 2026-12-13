"""Tracing: which commit broke the tests. The search names a commit only when it tested that commit and the one
before it, and says what it could not test rather than handing a person an innocent card."""
from __future__ import annotations

import os, subprocess, sys, tempfile
from typing import Callable

from p8lib.gitio import Done, PREFIX, commit_at, git
from p8lib.record import event

SKIP = 125  # the exit code Git bisect reads as "this commit cannot be tested", so it is left out of the search

# What one step of the search runs. A commit whose tests cannot run at all answers SKIP, never a failure: the
# project folder not there yet, the tests not there yet, and pytest's own 4 and 5, which say it could not collect
# anything to judge the commit by. Whether the interpreter has pytest is asked once, before the search, since it is
# the same interpreter at every commit. A skipped test proves nothing, so a run with skips counts as broken, as it
# does when a card closes.
STEP = """cd %(dir)s 2>/dev/null || exit %(skip)d
[ -e %(tests)s ] || exit %(skip)d
out=$(%(py)s -B -m pytest -q -x -p no:cacheprovider %(tests)s 2>&1); rc=$?
case $rc in 4|5) exit %(skip)d;; esac
echo "$out" | tail -1 | grep -q skipped && exit 1
exit $rc
"""


def step_script(tests: str, path: str) -> str:
    """Write the shell the search runs at every commit, including the two it checks before the search starts. It is
    a file and not an argument, so what Git echoes at each step is one short line and its report stays readable."""
    with open(path, "w") as f:
        f.write(STEP % {"dir": PREFIX or ".", "tests": tests, "py": sys.executable, "skip": SKIP})
    os.chmod(path, 0o755)
    return path


# Whether pytest is installed for an interpreter, asked without importing it: finding it costs a tenth of loading it.
FINDS_PYTEST = "import importlib.util, sys; sys.exit(importlib.util.find_spec('pytest') is None)"


def runner_missing(py: str) -> str | None:
    """Why this interpreter can test no commit at all, or None when it can. Asked before a single commit is checked
    out, because a missing runner is knowable here and not after a hundred checkouts. [PHIL-22]"""
    if subprocess.run([py, "-B", "-c", FINDS_PYTEST], capture_output=True).returncode:
        return ("p8: %s has no pytest, so no commit can be tested and no commit can be blamed. Install pytest for "
                "this interpreter, or run find-break with one that has it." % py)
    return None


def ran(script: str, work: str) -> int:
    """The verdict of one commit, already checked out: 0 passed, SKIP could not be tested, anything else failed."""
    return subprocess.run(["sh", script], cwd=work, capture_output=True).returncode


def skipped_commits(log: str) -> list[str]:
    """The commits the search could not test, from Git's own record of the bisect."""
    return [l.split()[-1] for l in log.splitlines() if l.startswith("git bisect skip ")]


def culprit(sha: str) -> None:
    """Name the commit the search proved bad, with the card and the agent its message carries."""
    body = git("log", "-1", "--format=%h %s%n%b", sha).stdout
    who = [l for l in body.splitlines() if l.startswith(("Card: ", "Agent: "))]
    print("first bad commit: " + body.splitlines()[0])
    print("\n".join(who) if who else "made by the design stage, outside any card")
    event("break_found", commit=sha[:8], card=next((l[6:] for l in who if l.startswith("Card: ")), None))


def counted(left: list[str]) -> str:
    """How many commits the search could not test, in words that read right for one of them."""
    return "1 commit" if len(left) == 1 else "%d commits" % len(left)


def undecided(out: str, left: list[str], good: str) -> str:
    """Why the search names nobody. Git refuses to name a first bad commit while a commit it could not test could
    still hold the break, and so does this: an untested commit is not an innocent one."""
    said = "\n".join(out.strip().splitlines()[-10:])
    if left:
        return ("p8: %s between %s and HEAD could not be tested, so the break could be in any of them and this names "
                "no commit, no card and no agent:\n%s\nWhat Git said:\n%s"
                % (counted(left), good[:8], "\n".join(c[:8] for c in left), said))
    return "p8: the search reached no single commit, so it names no commit, no card and no agent. What Git said:\n" + said


def search(run: Callable[..., Done], script: str, head: str, good: str) -> None:
    """Bisect between the two commits this has already tested, and report only what it can prove."""
    run("bisect", "start", head, good)
    done = run("bisect", "run", script)
    left = skipped_commits(run("bisect", "log").stdout)
    if done.returncode:  # 0 only when the first bad commit was found. The words of the report change between versions of Git
        sys.exit(undecided(done.stdout + "\n" + done.stderr, left, good))
    culprit(run("rev-parse", "refs/bisect/bad").stdout.strip())
    if left:
        print("%s in the range could not be tested and took no part in the search." % counted(left))


def before_the_search(work: str, run: Callable[..., Done], script: str, good: str) -> bool:
    """Test the two ends the search rests on. HEAD must fail, or there is nothing to find, and the good commit must
    pass, or every verdict after it is meaningless. Either way no commit is named. True to carry on."""
    if ran(script, work) == 0:
        print("the tests pass at HEAD, nothing to find")
        return False
    run("checkout", "-q", "--detach", good)
    at_good = ran(script, work)
    if at_good == SKIP:
        sys.exit("p8: the tests cannot run at %s, the commit given as good, so nothing after it can be judged "
                 "against it and this names no commit, no card and no agent." % good[:8])
    if at_good != 0:
        sys.exit("p8: the tests already fail at %s, the commit given as good, so the break is at or before it and "
                 "this names no commit, no card and no agent. Give an earlier --good that passes." % good[:8])
    return True


def trace(good: str | None, tests: str) -> None:
    """Find the commit that broke the tests, in a spare worktree so the shared folder is untouched."""
    missing = runner_missing(sys.executable)
    if missing:
        sys.exit(missing)
    head = commit_at("HEAD")
    good = commit_at(good) if good else git("rev-list", "--max-parents=0", head).stdout.split()[0]
    work = tempfile.mkdtemp(prefix="p8-bisect-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, head)
    run: Callable[..., Done] = lambda *c: subprocess.run(["git", *c], cwd=work, capture_output=True, text=True)
    script = step_script(tests, work + ".sh")
    try:
        if before_the_search(work, run, script, good):
            search(run, script, head, good)
    finally:
        run("bisect", "reset")
        git("worktree", "remove", "--force", work, check=False)
        os.unlink(script)
