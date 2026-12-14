"""What proves a card's work before it closes: its module's tests, or the verification the trunk already has."""
from __future__ import annotations

import os, subprocess, sys, tempfile, time
from typing import Callable

from p8lib.gitio import PREFIX, ROOT, commit_at, git, schematic, tree_of
from p8lib.record import events
from p8lib.check import core_says
from p8lib.clauses import clauses
from p8lib.delivery.core import built
from p8lib.delivery.surface import standing

ALL = ["tests"]                  # what judges a module with no tests of its own

def tests_of(module: str, there: Callable[[str], bool]) -> list[str]:
    """The folders that hold a module's tests, for p8 test and p8 done alike: the homes the schematic gives it under
    tests/ that are there, or all the tests when it has none. A schematic with no homes has them in tests/<module>."""
    found = next((m for m in schematic()["modules"] if m["id"] == module), None)
    if found is None:
        sys.exit("p8: no module %s in the schematic, so it has no tests to run." % module)
    homes: list[str] = found.get("homes") or ["tests/" + module]
    return [h for h in homes if h.split("/")[0] == "tests" and there(h)] or ALL

def run_tests(targets: list[str], where: str = ROOT) -> tuple[int, float, str]:
    """Run pytest on targets in the project, or in a copy of it: its status, the seconds it took and what it printed."""
    t0 = time.time()
    r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "-x", "-p", "no:cacheprovider", *targets], cwd=where, capture_output=True, text=True)
    return r.returncode, round(time.time() - t0, 2), (r.stdout + r.stderr)

def verified_already(module: str) -> str | None:
    """What already settles a module's tests on the trunk as it stands, so p8 done does not run them again. A module
    with tests of its own is settled when each of them passed here on exactly the content it would run on now. One
    with none is judged by everything p8 commit verified on the same tree: every test under verify.mode strict, what
    the change owed otherwise. A run that skipped a test settles nothing, and under strict neither does one that ran none."""
    if tests_of(module, lambda home: bool(git("ls-tree", "HEAD", home).stdout.strip())) != ALL:
        return standing(module, commit_at("HEAD"))
    tree = tree_of(commit_at("HEAD"))
    last = next((e for e in reversed(events()) if e["kind"] == "verified" and e.get("tree") == tree), {})
    said = last.get("summary", "")
    owed = last.get("mode") in ("surface", "lucky")
    return said if (owed or "passed" in said) and "skipped" not in said else None

def say_untested(card: str) -> None:
    """Name the clauses a card's commits added that no test names. It is information: a builder finds rules worth
    keeping where the cap leaves no room for a test, and whoever reads this knows what nothing guards yet."""
    added = {i for i, c in clauses()[0].items() if c["card"] == card}
    told = core_says(["clauses"], or_installed=True) if added else None
    bare = [l.split()[0] for l in (told.stdout if told else "").splitlines() if l.endswith("  [no test names it]") and l.split()[0] in added]
    if bare:
        print("no test names %d of the clauses this card added: %s. The card is done all the same. A test that names one in "
              "its docstring guards it." % (len(bare), ", ".join(bare)))

def committed_tests(module: str) -> tuple[int, float, str]:
    """Run a module's contract tests on the committed work: in a spare checkout of the last commit, as p8 commit
    judges, so no unfinished file that lies in the shared folder takes part, and with the p8b built from that commit's
    core, as p8 commit gives its copy. A module with no tests of its own is judged by all of them."""
    work = tempfile.mkdtemp(prefix="p8-done-")
    os.rmdir(work)
    head = commit_at("HEAD")
    git("worktree", "add", "-q", "--detach", work, head)
    try:
        why, _ = built(work, head)  # the stories run the p8b a user runs, as p8 commit's do, never only the Python path
        if why:
            return 1, 0.0, why
        where = os.path.join(work, PREFIX)
        return run_tests(tests_of(module, lambda home: os.path.isdir(os.path.join(where, home))), where)
    finally:
        git("worktree", "remove", "--force", work, check=False)
