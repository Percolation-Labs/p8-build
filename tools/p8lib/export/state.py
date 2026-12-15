"""The whole live state of a project, as the core reads it: p8 status prints it, and every board commit carries it as
state.json, written by p8b write."""
from __future__ import annotations

import time

from p8lib.gitio import Args
from p8lib.record import SEEN
from p8lib.check import core_says
from p8lib.claim.asking import worked
from p8lib.sync import sync
from p8lib.claim.board import card_lines, parked_lines
from p8lib.claim.waits import installed_answers, needs_now, passed_on

def cmd_status(a: Args) -> None:
    """The whole live state of the project in under a second, from local refs and with no network: each agent as
    working, blocked, finished or stopped, the open cards nobody took in time, the unclaimed needs, every fault line, the trunk
    and its last build. The same JSON is kept on the board as one file, written in the commit of every event, all but
    the fault lines of done cards whose commit never reached origin's trunk: those say what this clone holds.
    With --cards the cards on the board come first, and --all lists the finished ones too; --parked gives only the
    cards on the roadmap, each with why it waits."""
    if a.parked:
        print("\n".join(parked_lines()))  # read off the board alone, so it needs no p8b
        return
    if a.cards and not a.json:
        sync()  # the cards are what the board says now, as everyone's clone has it
        print("\n".join(card_lines(needs_now(), a.all)), flush=True)
    seen = worked(time.time())
    words = ["status"] + ["--json"] * bool(a.json)
    r = core_says(words + (["--worked", seen] if seen else []), or_installed=True)
    passed_on(r) if r else installed_answers(words)

SEEN.append(lambda: worked(time.time()))  # what p8b write reads to write the state file of each board commit this tool makes
