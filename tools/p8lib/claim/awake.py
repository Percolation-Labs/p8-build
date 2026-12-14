"""How long this machine slept, so that its sleep is never taken for the silence of the agents on it. [LEASE-9]"""
from __future__ import annotations

import json, os, tempfile, time
from dataclasses import asdict, dataclass, field

from p8lib.gitio import P8DIR

KEPT = os.path.join(P8DIR, "awake.json")

SLEPT = 60.0   # seconds the two clocks may part between two looks before it counts as sleep: less is a clock set right
MANY = 50      # how many sleeps are kept

@dataclass(frozen=True)
class Awake:
    """What the last look at the clocks found, and the sleeps before it."""
    wall: float                # the time of day at the last look
    up: float                  # the seconds this machine had been awake by then
    sleeps: list[list[float]] = field(default_factory=list)  # each sleep: when it was found out, and how long it was

def uptime() -> float:
    """The seconds this machine has been awake since it started, by the clock that stands still while it sleeps."""
    return time.clock_gettime(getattr(time, "CLOCK_UPTIME_RAW", time.CLOCK_MONOTONIC))

def last_look() -> Awake | None:
    """What was kept, or None when nothing was or it cannot be read, and then no sleep is known of."""
    try:
        with open(KEPT) as f:
            return Awake(**json.load(f))
    except (OSError, ValueError, TypeError):
        return None

def look() -> list[list[float]]:
    """Compare the two clocks with how they stood at the last look: what the time of day gained on the time awake was
    sleep. Every command of an agent looks, so a sleep is found out by the first one after the wake. After a restart
    the time awake begins again and nothing is known of the time between. Both are the machine's own clocks, so a
    virtual now, in which no machine sleeps, finds none."""
    was, wall, up = last_look(), time.time(), uptime()
    sleeps = was.sleeps if was else []
    gained = (wall - was.wall) - (up - was.up) if was and up >= was.up else 0.0
    if gained > SLEPT:
        sleeps = (sleeps + [[wall, gained]])[-MANY:]
    elif was and 0 <= wall - was.wall < SLEPT:
        return sleeps  # looked at a moment ago
    os.makedirs(P8DIR, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=P8DIR, delete=False) as f:
        json.dump(asdict(Awake(wall, up, sleeps)), f)
    os.replace(f.name, KEPT)
    return sleeps

def slept_since(then: float) -> float:
    """The seconds this machine slept after a moment, as far as it was looked at."""
    return sum(secs for found, secs in look() if found > then)
