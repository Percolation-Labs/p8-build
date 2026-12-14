"""When the holder of a card was last heard from on it: the one answer p8 status, a hand-back and a lease go by."""
from __future__ import annotations

import os

from p8lib.gitio import P8DIR, PREFIX
from p8lib.record import events
from p8lib.delivery.scratch import ledger, space
from p8lib.heliograph import signals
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

def last_heard(holder: str | None, card: str, now: float) -> float | None:
    """The newest of an agent's events on a card, its flash for it and its work in the scratch space. None when the
    holder has given no sign at all."""
    seen = [float(e["t"]) for e in events() if e.get("agent") == holder and e.get("card") == card and e.get("t")]
    flash = signals().get(holder or "", {})
    seen += [float(flash["t"])] if flash.get("card") == card and flash.get("t") else []
    return max(seen + [t for t in [worked_here(card, now)] if t], default=None)

def declared_step(holder: str | None, card: str) -> tuple[float, float] | None:
    """The newest step the holder declared on a card with p8 progress --minutes: when, and how many minutes it said.
    It is a progress event on the board, so every machine reads the same one."""
    said = [(float(e["t"]), float(e["minutes"])) for e in events() if e.get("kind") == "progress" and e.get("agent") == holder
            and e.get("card") == card and isinstance(e.get("minutes"), (int, float)) and e["minutes"] > 0]
    return said[-1] if said else None

def silent_minutes(holder: str | None, card: str, now: float) -> float | None:
    """How long since the agent holding this card was last heard from on it. None when it never was, which is a card
    claimed and not worked yet, not a lease that has run out."""
    last = last_heard(holder, card, now)
    return (now - last) / 60 if last is not None else None
