"""Following: the other way finished files arrive. p8b follow replays, verifies and lands the trunk."""
from __future__ import annotations

import os, sys

from p8lib.gitio import Args, RUNNING
from p8lib.check import core_says, installed_answers
from p8lib.delivery.tidying import tidied

def cmd_follow(a: Args) -> None:
    """Bring the workspace in step with main on origin: p8b follow replays, verifies with this tool's verifier and
    lands it all. First the view checkout and the scratch space of every card that has ended are given up."""
    tidied()  # before anything that can stop the follow: what ended is given up whether or not the trunk has moved
    agent = getattr(a, "agent", None)
    r = core_says(["follow", "--tool", os.path.dirname(os.path.dirname(RUNNING))] + (["--agent", agent] if agent else []))
    if r is None:
        installed_answers(sys.argv[1:])
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    if r.returncode:
        sys.exit(r.returncode)
