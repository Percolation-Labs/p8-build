"""Blame: whether a commit that failed broke the tests, or met a trunk that was already red."""
from __future__ import annotations

import re

from p8lib.gitio import ZERO, git
from p8lib.delivery.tracing import trace
from p8lib.delivery.verifying import Verdict, clean_copy_verdict

NAMED = re.compile(r"^(?:FAILED|ERROR) (\S+)", re.M)  # how pytest names a test that did not pass, in its last lines

CANNOT = "p8: dune is not here"  # how a clean copy says that this machine cannot judge it, which says nothing of any commit

WHOLE = "short test summary info"  # what stands above that list, so the list is whole where this is seen

def failures(v: Verdict) -> set[str] | None:
    """The tests a run names as failed. None when its last lines are cut inside the list, which then proves nothing."""
    found = set(NAMED.findall(v.detail))
    return None if found and WHOLE not in v.detail else found

def compared(was: Verdict, v: Verdict) -> str:
    """How a commit fails beside the way its parent does: the same way, with more of its own, or in another place."""
    before, now = failures(was), failures(v)
    if was.failure != v.failure or before is None or now is None:
        return "fails too: %s. Whether yours adds to it cannot be told" % (was.failure or "").removeprefix("p8: ")
    if now - before:
        return "fails too, and these fail only with yours: " + ", ".join(sorted(now - before))
    return "fails the same way, so your work is not what broke it"

def traced(tests: list[str]) -> None:
    """Trace the red trunk to the commit that broke these tests, from the trunk origin last showed, and record it as
    a break found here, which the watchdog counts as an escape. A trace that names nobody says why and records
    nothing; it never stops the refusal it is part of."""
    good = git("rev-parse", "-q", "--verify", "refs/remotes/origin/main", check=False).stdout.strip()
    if not tests or not good:
        return
    print("p8: tracing the red trunk to the commit that broke %s" % ", ".join(tests), flush=True)
    try:
        trace(good, " ".join(sorted({t.split("::")[0] for t in tests})))
    except SystemExit as e:
        print(e.code if isinstance(e.code, str) else "p8: the trace named no commit")

def red_before(before: str, v: Verdict) -> list[str]:
    """What an agent is told when the commit under its own does not pass either, and nothing when it does. The trunk
    is tested only here, after a failure, so a commit that passes pays nothing for the question. The commit is refused
    all the same: while the trunk is red, no run can tell a fault in the work from the one that is already there."""
    if before == ZERO or v.budget:  # a run that is weighed has passed, and is refused for its time alone
        return []
    if (v.failure or "").startswith(CANNOT):
        return ["p8: nothing was judged, so this says nothing of your work or of the trunk. Commit again once what is named above is installed here."]
    was = clean_copy_verdict(before, v.tests)  # the same tests, so the two runs are compared like for like
    if was.failure is None:
        return []
    traced(sorted(failures(was) or []))
    return ["p8: the trunk was already red. Its last commit before yours, %s, %s." % (before[:7], compared(was, v)),
            "p8: yours is still not kept, because while the trunk is red no run can tell a fault in it from the one already there. "
            "p8 find-break names the commit that broke the trunk and its card. Once that is mended, commit again."]
