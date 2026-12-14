"""When the holder of a card was last heard from on it: the one answer p8 status, a hand-back and a lease go by."""
from __future__ import annotations

import os

from p8lib.gitio import Json, P8DIR, PREFIX
from p8lib.record import Event, events
from p8lib.delivery.scratch import ledger, space
from p8lib.heliograph import own_words, signals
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

def at_step(said: Json, words: str) -> str:
    """Words an agent gave with a step, as they are repeated: with the step, unless it counted none."""
    return "step %s of %s, %s" % (said["step"], said["of"], words) if said.get("of") else words

def worded(e: Event, card: str, since: float) -> str | None:
    """What an event of its holder says of the work on a card, or none: its progress there, a note there, and a note that
    names no card or a need, made since it took the card. The card a need names is that of the file it asks for."""
    kind, here, held = e.get("kind"), e.get("card") == card, float(e["t"]) >= since
    if kind == "progress" and here:
        return at_step(e, str(e["note"]))
    if kind == "need" and (here or held):
        return "it asked for %s: %s" % (e["path"], e["why"])
    return str(e["text"]) if kind == "note" and (here or (held and not e.get("card"))) else None

def one_line(words: str) -> str:
    """Words as one line, whatever they hold, as p8b watch prints them."""
    return "".join(" " if ord(c) < 32 or ord(c) == 127 else c for c in words)

def last_words(ev: list[Event], flash: Json, holder: str, card: str) -> str | None:
    """The last thing the holder of a card itself said of its work, on one line: an event of words or a flash, never what
    the tool flashes by itself. flash is the one it has on the card, if any. p8b watch quotes the same in watch_stopped.ml."""
    mine = [e for e in ev if e.get("agent") == holder and e.get("t")]
    since = max((float(e["t"]) for e in mine if e.get("kind") == "claim" and e.get("card") == card), default=float("inf"))
    said = [(float(e["t"]), w) for e in mine for w in [worded(e, card, since)] if w]
    said += [(t, at_step(flash, note)) for t, note in [own_words(flash) or (0.0, "")] if note]
    return one_line(max(said, key=lambda s: s[0])[1]) if said else None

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
