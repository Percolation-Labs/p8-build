"""Delivery: verify locally, deliver as a pull request written as an ADR, trace a break. Its other parts are
landing, scratch, view, finished, following, tidying, cheap, verifying and tracing."""
from __future__ import annotations

import os, sys

from p8lib.gitio import ENTRY, Args, commit_at, git
from p8lib.jurisdiction import changed_paths
from p8lib.check import core_says
from p8lib.delivery.cheap import TOOL_FIRST, cheap_findings
from p8lib.delivery.tracing import trace
from p8lib.delivery.verifying import verified

def judge() -> None:
    """What a verifier older than p8b verify asks of a clean copy, by this name: the copy's own p8b judges it."""
    r = core_says(["judge", "--tools", os.path.dirname(os.path.realpath(ENTRY)), "--python", sys.executable])
    print(r.stdout if r else "")

def cmd_pr(a: Args) -> None:
    """Deliver the newest verified commit on main as a pull request branch, with everything before it, the decision in
    its message: p8b pr decides and writes it. The title starts with 'ADR: ', and the description is read from a file."""
    from p8lib.claim.waits import installed_answers, passed_on  # asked here: p8lib.claim imports this package
    passed_on(core_says(["pr", a.name, "--title", a.title, "--body", a.body]) or installed_answers(sys.argv[1:]))

def cmd_find_break(a: Args) -> None:
    """The local, Python-only tracer: which commit broke the tests. Git bisect does the search in a spare worktree,
    so the shared directory is untouched. It names a commit only when it tested that commit and the one before it,
    and says what it could not test instead. The central build does not use this. It traces a break with p8b trunk."""
    trace(a.good, a.tests)

def cmd_verify(a: Args) -> None:
    """What a contributor owes before delivering: the schematic check and the tests the delivery owes, on their own
    machine. It tests the committed work in a spare checkout, never the working directory, so what is verified is
    exactly what will be delivered. Nothing here runs on a pull request or a branch."""
    head = commit_at("HEAD")
    found = cheap_findings(head)  # the cheapest point of this command: nothing is built over a cap or a boundary
    if found:
        print("\n".join(found))
        sys.exit(TOOL_FIRST)
    v = verified(a.agent, head, tier="delivery")
    if v.failure:
        print(v.detail)
        sys.exit(v.failure)
    left = [p for p in changed_paths() if not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    print("verified in %.2fs of processor time: %s" % (v.secs, v.summary))
    if left:
        print("note: %d changed files are not committed and were not part of this. They will not be delivered." % len(left))
