"""p8 open --wait: an agent refused a file or a card waits for it as an event (ADR M9). It looks once, then watches the
board's ref on origin with git ls-remote, one cheap round-trip that carries no objects, and looks again only when the
board moved or a holder's lease ran out. Waiters on one file go in the order they were refused."""
from __future__ import annotations

import sys, time
from dataclasses import dataclass

from p8lib.gitio import Args, BOARD, Json, git, now
from p8lib.record import Card, all_cards, events
from p8lib.sync import has_origin, sync
from p8lib.claim.asking import core, who
from p8lib.claim.waits import installed_answers
from p8lib.claim.holding import lease_term

WAITING = 3  # the exit of a look that finds the thing still held, as a refused ask exits

@dataclass(frozen=True)
class Look:
    """What one look found: the things still held, each said in words, and the soonest time a holder's lease runs
    out, when one runs out at all."""
    held: list[str]
    lapses: float | None

def refused_first(path: str, said: list[Json], since: float) -> dict[str, float]:
    """When each agent was first refused this file since that time, by the occupied events on the record."""
    first: dict[str, float] = {}
    for e in said:
        if e.get("kind") == "occupied" and e.get("path") == path and float(e.get("t") or 0) >= since:
            first.setdefault(str(e.get("agent")), float(e.get("t") or 0))
    return first

def granted_last(path: str, said: list[Json]) -> dict[str, float]:
    """When each agent was last granted this file, by the lease events on the record."""
    return {str(e.get("agent")): float(e.get("t") or 0) for e in said if e.get("kind") == "lease" and path in (e.get("files") or [])}

def ahead(path: str, agent: str, said: list[Json], at: float, term: int) -> str | None:
    """The agent before this one in the queue for a file, or none when it is this one's turn. The queue is every agent
    refused the file within the last flow.quiet_minutes that has not been granted it since, in the order of its first
    refusal there; one refused longer ago and silent since has stopped waiting."""
    granted = granted_last(path, said)
    queue = sorted((t, a) for a, t in refused_first(path, said, at - 60 * term).items() if granted.get(a, -1.0) < t)
    names = [a for _, a in queue]
    return None if agent not in names or names[0] == agent else names[0]

def file_held(f: dict[str, object], card: str) -> str | None:
    """Who holds a file in words, as p8b who answered for it, or none when this card may have it: nobody holds it,
    its holder's lease ran out, or this card holds it already."""
    if "card" not in f or f.get("lapsed") or f.get("card") == card:
        return None
    return "%s is held by %s on card %s%s" % (f["path"], f.get("holder"), f["card"], " until %s UTC" % f["until"] if "until" in f else "")

def in_line(path: str, agent: str, said: list[Json], at: float) -> str | None:
    """Who goes before this agent for a free file, in words, or none when it is this agent's turn."""
    first = ahead(path, agent, said, at, lease_term())
    return "%s is free, and %s was refused it first" % (path, first) if first else None

def card_held(cid: str, cards: dict[str, Card]) -> str | None:
    """A card in words while an agent has it in hand, or none once it is open, parked or done."""
    c = cards.get(cid) or {}
    return "card %s is in the hands of %s" % (cid, c.get("owner")) if c.get("status") == "doing" else None

def look(a: Args) -> Look:
    """One look at every thing waited for, on the board as this clone holds it."""
    cards, at = all_cards(), now()
    files = [t for t in a.things if t not in cards]
    found = who(files)
    held = [w for w in (card_held(t, cards) for t in a.things if t in cards) if w]
    lapses: list[float] = []
    said = events()
    for path in files:
        f = found.get(path, {"path": path})
        words = file_held(f, a.card) or in_line(path, a.agent, said, at)
        held += [words] if words else []
        lapses += [at + 60 * float(f["left"])] if isinstance(f.get("left"), (int, float)) else []  # type: ignore[arg-type]
    return Look(held, min(lapses) if lapses else None)

def board_on_origin() -> str:
    """Where origin's board stands: one git ls-remote, which fetches nothing. Empty with no origin."""
    if not has_origin():
        return ""
    return git("ls-remote", "origin", BOARD, check=False).stdout.split("\t")[0].strip()

def cmd_wait(a: Args) -> None:
    """Wait for files or cards to free, and wake as soon as they do: when every file is free for this card, or its
    holder's lease ran out, and this agent is first in line, and every card named has left its holder's hands. It
    watches the board's ref on origin every --every seconds, and fetches and looks again only when it moved or a lease
    ran out. With --look it looks once and exits 0 when the things are free for it, 3 when not, saying why. With no
    core here nobody's lease can be read, so the release installed on this machine answers, or it is said so."""
    if not core() and set(a.things) - set(all_cards()):
        installed_answers(sys.argv[1:])
    started, seen = now(), board_on_origin()
    if seen and seen != git("rev-parse", "--verify", "-q", BOARD, check=False).stdout.strip():
        sync()  # the first look is on the board as origin holds it, never on what this clone saw last
    found = look(a)
    while found.held and not a.look:
        time.sleep(a.every)
        moved, ran_out = board_on_origin(), found.lapses is not None and now() >= found.lapses
        if moved != seen or ran_out:
            seen = moved
            sync()
            found = look(a)
    if found.held:
        print("waiting: " + "; ".join(found.held))
        sys.exit(WAITING)
    print("free: %s, after %.0f s. Ask for it again now." % (", ".join(a.things), now() - started))
