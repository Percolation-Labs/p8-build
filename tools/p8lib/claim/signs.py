"""When a card's scratch space last changed on this machine: the sign of work only this tool sees, which p8b's lease reads."""
from __future__ import annotations

import os

from p8lib.gitio import P8DIR, PREFIX
from p8lib.delivery.scratch import ledger, space
from p8lib.claim.awake import slept_since

def worked_here(card: str, now: float) -> float | None:
    """When the scratch space of a card last changed, read from this machine's file times. A saved or deleted copy
    counts, p8 open counts because it writes the ledger, and p8 try because it lays every open file into the card's view
    anew, which gives the folder it lies in a new time. Another machine does not see file times: there an
    agent is heard from by its events and its flashes, and every command on a card flashes it (working.py).
    The time is moved on by what this machine slept since, because nobody on it could work then, so after a night the
    agents here are as quiet as they were when the lid closed and the first to ask takes nothing from the others."""
    home = space(card)
    tried = [os.path.join(P8DIR, "view", card, PREFIX, os.path.dirname(p)) for p in ledger(card)]
    paths = tried + [home + ".json"] + [p for d, _, files in os.walk(home) for p in [d] + [os.path.join(d, f) for f in files]]
    times = [os.lstat(p).st_mtime for p in paths if os.path.lexists(p)]
    last = max((t for t in times if t <= now), default=None)  # a copy keeps the time of its file, which may lie ahead
    return None if last is None else min(now, last + slept_since(last))
