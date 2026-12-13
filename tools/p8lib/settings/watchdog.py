"""The watchdog on luck. verify.mode lets commits and deliveries spend less than the whole suite, and the trunk build
runs the whole suite once. A break that build traces to a commit verified under surface or lucky is an escape: the
surface the schematic declares did not cover what the commit could break. Each escape is recorded with its commit,
card and agent, and opens a need on the schematic. Enough escapes in the window, or a trunk red for longer than its
limit, step the mode one level stricter by themselves, record why on the board and wake the coordinator. The mode
is looked at whenever a run asks which mode is in force, so a loop of escapes is seen at the next run after the
trunk build that showed it, never at the end.
"""
from __future__ import annotations

import json
from dataclasses import dataclass

from p8lib.gitio import PROJECT, git, now
from p8lib.record import Event, event, events

LADDER = ["lucky", "surface", "strict"]  # from least spent to most, so one step stricter is one place to the right
BUILDS = ("refs/heads/p8-builds", "refs/remotes/origin/p8-builds")  # where the trunk builds are recorded
SCHEMATIC = ".p8/schematic.json"  # where an escape's need goes: the declared surface was wrong

@dataclass(frozen=True)
class Build:
    """One build of the trunk, as p8b mark recorded it."""
    commit: str
    t: float
    broke: bool
    first_bad: str | None
    card: str | None
    agent: str | None

@dataclass(frozen=True)
class Watch:
    """What the watchdog sees. escapes are those in the window. red_since is when the trunk went red and stayed red,
    green_at when it was last green, mode the mode in force and why the reason a step put it there, if one did."""
    escapes: list[Build]
    red_since: float | None
    green_at: float | None
    mode: str
    why: str | None

def parsed(line: str) -> Build | None:
    """A build from the JSON line of its record. None for a line that is not a build of this project."""
    try:
        j = json.loads(line)
    except ValueError:
        return None
    if j.get("kind") != "build" or j.get("project") != PROJECT:
        return None
    return Build(j["commit"], float(j.get("t") or 0), bool(j.get("broke")), j.get("first_bad"), j.get("card"), j.get("agent"))

def builds() -> list[Build]:
    """Every recorded build of this project's trunk, oldest first, from the local and the fetched record together."""
    seen: dict[tuple[str, float], Build] = {}
    for ref in BUILDS:
        out = git("log", "--format=%b%x00", "-F", "--grep", '"project":"%s"' % PROJECT, ref, check=False).stdout
        for body in out.split("\0"):
            b = parsed((body.strip().splitlines() or [""])[0])
            if b:
                seen[(b.commit, b.t)] = b
    return sorted(seen.values(), key=lambda b: b.t)

def local_breaks(ev: list[Event]) -> list[Build]:
    """The breaks traced on a machine, by p8 find-break or by a commit taken back on a red trunk, as builds that
    broke: an escape found locally counts as one the trunk build found, so the watch is never blind while nothing
    reaches main."""
    return [Build("local", float(e["t"]), True, e.get("commit"), e.get("card"), None) for e in ev if e["kind"] == "break_found"]

def escaped(b: Build, modes: dict[str, str]) -> bool:
    """Pure: whether a build is an escape: it broke, it named the first bad commit, and that commit was verified
    under a mode that ran less than everything. modes holds the mode of each verified commit, by its short hash."""
    return b.broke and bool(b.first_bad) and modes.get((b.first_bad or "")[:8]) in ("surface", "lucky")

def red_since(trunk: list[Build]) -> float | None:
    """Pure: when the trunk went red, if its newest build broke: the first build of the broken run it ends."""
    since = None
    for b in trunk:
        since = (since or b.t) if b.broke else None
    return since

def stricter(mode: str) -> str:
    """One step up the ladder, and strict stays strict."""
    return LADDER[min(LADDER.index(mode) + 1, len(LADDER) - 1)]

def in_force(configured: str, ev: list[Event]) -> tuple[str, str | None]:
    """Pure: the mode in force and why it differs from the setting. A step the watchdog took holds until the setting
    is set again with p8 set, which a person or the coordinator does once the surface is mended."""
    last_set = max((e["t"] for e in ev if e["kind"] == "setting" and e.get("key") == "verify.mode"), default=0.0)
    steps = [e for e in ev if e["kind"] == "mode" and e["t"] > last_set]
    return (steps[-1]["mode"], steps[-1].get("why")) if steps else (configured, None)

@dataclass(frozen=True)
class Seen:
    """What the trunk says, before anything is recorded: the watch as it stands, the escapes nobody recorded yet, and
    why the mode should step, when it should."""
    watch: Watch
    new: list[Build]
    step: str | None

def seen(configured: str, escapes_max: int, window_hours: int, red_minutes: int, now: float) -> Seen:
    """Read the trunk builds and the board, and record nothing: what p8 status shows."""
    ev, trunk = events(), builds()
    modes = {e.get("commit", "")[:8]: e.get("mode", "strict") for e in ev if e["kind"] == "verified"}
    breaks = sorted(trunk + local_breaks(ev), key=lambda b: b.t)
    found = list({b.first_bad: b for b in reversed(breaks) if escaped(b, modes)}.values())  # one escape for each commit, at its first sighting
    named = {e.get("commit") for e in ev if e["kind"] == "escape"}
    window = [b for b in found if now - b.t <= window_hours * 3600]
    red = red_since(trunk)
    mode, why = in_force(configured, ev)
    reason = cause(len(window), escapes_max, window_hours, red, red_minutes, now)
    due = reason if reason and mode != "strict" and not stepped_since(ev, max([b.t for b in window] + [red or 0.0])) else None
    green = max((b.t for b in trunk if not b.broke), default=None)
    return Seen(Watch(window, red, green, mode, why), [b for b in found if b.first_bad not in named], due)

def looked(configured: str, escapes_max: int, window_hours: int, red_minutes: int) -> Watch:
    """Look at the trunk, record each new escape, step the mode one level stricter if luck stopped paying, and say
    what is in force. Every run that chooses what to verify asks this first."""
    s = seen(configured, escapes_max, window_hours, red_minutes, now())
    for b in s.new:
        record_escape(b)
    if s.step is None:
        return s.watch
    mode = stricter(s.watch.mode)
    event("mode", agent="watchdog", mode=mode, why=s.step)
    event("note", agent="watchdog", to="coordinator", text="verify.mode stepped to %s by itself: %s" % (mode, s.step))
    return Watch(s.watch.escapes, s.watch.red_since, s.watch.green_at, mode, s.step)

def told(w: Watch, configured: str, escapes_max: int, window_hours: int, now: float) -> str:
    """The line p8 status prints: the mode in force, the escapes in the window and the minutes since green."""
    mode = w.mode if w.mode == configured else "%s (set to %s, stepped by the watchdog: %s)" % (w.mode, configured, w.why)
    green = "no green trunk build on record" if w.green_at is None else "trunk last green %d minutes ago" % ((now - w.green_at) // 60)
    return "verify.mode %s, %d escapes in %d hours of the %d that step it, %s" % (mode, len(w.escapes), window_hours, escapes_max, green)

def cause(escapes: int, escapes_max: int, window_hours: int, red: float | None, red_minutes: int, now: float) -> str | None:
    """Pure: why luck stopped paying, or None while it pays."""
    if escapes >= escapes_max:
        return "%d escapes in %d hours, at the limit of %d: a trunk build or a trace on a machine caught what the cheaper tier passed" % (escapes, window_hours, escapes_max)
    if red is not None and now - red > red_minutes * 60:
        return "the trunk has been red for %d minutes, past the limit of %d" % ((now - red) // 60, red_minutes)
    return None

def stepped_since(ev: list[Event], t: float) -> bool:
    """Whether the watchdog already stepped for what it sees: a step after the newest build that caused it."""
    return any(e["kind"] == "mode" and e["t"] >= t for e in ev)

def record_escape(b: Build) -> None:
    """Name an escape on the board, with its commit, card and agent, and open a need on the schematic for it."""
    event("escape", agent="watchdog", commit=b.first_bad or "", card=b.card, culprit=b.agent, build=b.commit[:8])
    event("need", agent="watchdog", path=SCHEMATIC, card=None, holder=None,
          why="escape: %s traced a break to %s (card %s, agent %s), which passed a cheaper tier of verify.mode. "
              "The surface the schematic declares for that change missed a test it can break: draw the arrow it lacks."
              % ("this machine" if b.commit == "local" else "the trunk build", (b.first_bad or "")[:8], b.card, b.agent))
