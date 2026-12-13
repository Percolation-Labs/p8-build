"""Blame: whether a commit that failed broke the tests, or met a trunk that was already red."""
from __future__ import annotations

import re

from p8lib.gitio import ZERO
from p8lib.delivery.verifying import Verdict, clean_copy_verdict

NAMED = re.compile(r"^(?:FAILED|ERROR) (\S+)", re.M)  # how pytest names a test that did not pass, in its last lines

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

def red_before(before: str, v: Verdict) -> list[str]:
    """What an agent is told when the commit under its own does not pass either, and nothing when it does. The trunk
    is tested only here, after a failure, so a commit that passes pays nothing for the question. The commit is refused
    all the same: while the trunk is red, no run can tell a fault in the work from the one that is already there."""
    if before == ZERO or v.budget:  # a run that is weighed has passed, and is refused for its time alone
        return []
    was = clean_copy_verdict(before, v.tests)  # the same tests, so the two runs are compared like for like
    if was.failure is None:
        return []
    return ["p8: the trunk was already red. Its last commit before yours, %s, %s." % (before[:7], compared(was, v)),
            "p8: yours is still not kept, because while the trunk is red no run can tell a fault in it from the one already there. "
            "p8 find-break names the commit that broke the trunk and its card. Once that is mended, commit again."]
