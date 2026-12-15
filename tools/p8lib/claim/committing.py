"""The commit: p8b commit makes the files a card put beside the trunk, verifies them, records them and only then moves the trunk."""
from __future__ import annotations

import os, sys, time

from p8lib.gitio import Args, ENTRY, RUNNING
from p8lib.check import core_says, installed_answers
from p8lib.delivery.cheap import tool_is_committed
from p8lib.claim.asking import worked

def cmd_commit(a: Args) -> None:
    """Commit the files the card put inside its box, and nothing else, as p8b commit: made beside the trunk, verified
    from a clean copy of itself unless --no-verify is given, recorded on the board, and only then the trunk. A file
    edited in place, or one in no module or a module nobody holds, stops it unless --leave-unowned is given; so does a
    Clause id an earlier commit introduced, unless the message names it in a Supersedes line."""
    seen = worked(time.time())
    words = (["commit", a.card, "--agent", a.agent, "-m", a.message, "--tool", os.path.dirname(os.path.dirname(RUNNING)), "--entry", ENTRY]
             + ["--clauses", a.clauses] * bool(a.clauses) + ["--no-verify"] * (not a.verify) + ["--leave-unowned"] * bool(a.leave_unowned)
             + ["--no-cheap"] * (not tool_is_committed()) + ["--worked", seen] * bool(seen))
    r = core_says(words)  # the tool in the folder judges nobody's commit when it is itself uncommitted work
    if r is None:
        installed_answers(sys.argv[1:])
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    sys.exit(r.returncode)
