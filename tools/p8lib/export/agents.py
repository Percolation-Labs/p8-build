"""Every agent once, in exactly one state: working, blocked, finished or stopped. A silence is one of them, so nobody
has to guess what it means."""
from __future__ import annotations

from p8lib.gitio import Json
from p8lib.record import Event
from p8lib.claim.holding import lease_term
from p8lib.heliograph.roster import Identity, by_name

Row = dict[str, Json]           # one agent, or one card in play with its holder, as the state file keeps it

def current(named: dict[str, Identity], name: str) -> str:
    """The name an agent has now, for any name it has or had. One that never announced itself has only the one."""
    return named[name].name if name in named else name

def silent(minutes: float | None) -> bool:
    """Whether an agent has stopped: no sign of it at all, or none within flow.quiet_minutes, when its lease ends too."""
    return minutes is None or minutes > lease_term()

def with_cards(held: list[Row]) -> Row:
    """The state of an agent with work in hand. It is working if it works on any of its cards, and it is blocked only
    while it is heard from: one that named what it waits on and then fell silent has stopped."""
    heard = [h for h in held if not silent(h["last_sign_minutes_ago"])]
    going = [h for h in heard if h["state"] != "blocked"]
    signs = [h["last_sign_minutes_ago"] for h in held if h["last_sign_minutes_ago"] is not None]
    return {"state": "working" if going else "blocked" if heard else "stopped", "cards": [h["card"] for h in held],
            "reason": heard[0]["reason"] if heard and not going else None, "last_sign_minutes_ago": min(signs, default=None)}

def without_cards(names: set[str], role: str, ev: list[Event], flashes: dict[str, Json], now: float) -> Row:
    """The state of an agent with nothing in hand. It is finished when the last card it took is closed. Any other, and a
    coordinator or a verifier, whose work is no card, is working while it is heard from and stopped after that."""
    mine = [e for e in ev if e.get("agent") in names and e.get("t")]
    last = next((e for e in reversed(mine) if e.get("kind") in ("claim", "done")), {})
    signs = [float(e["t"]) for e in mine] + [float(flashes[n]["t"]) for n in names if flashes.get(n, {}).get("t")]
    quiet = round((now - max(signs)) / 60, 1) if signs else None
    done = last.get("kind") == "done" and role in ("", "builder")
    return {"state": "finished" if done else "stopped" if silent(quiet) else "working", "cards": [last.get("card")] if done else [],
            "reason": None, "last_sign_minutes_ago": quiet}

def roster_view(rows: list[Row], ev: list[Event], flashes: dict[str, Json], now: float) -> list[Row]:
    """Each agent once, under the name it has now: those that announced themselves, and any other that holds a card or
    just closed one, which rows gives."""
    named = by_name(ev)
    out: list[Row] = []
    for name in sorted({i.name for i in named.values()} | {current(named, str(r["agent"])) for r in rows}):
        one = named.get(name) or Identity(name, (), "", "", 0.0)  # it never announced itself, so nothing is known but its name
        names = {name, *one.aliases}
        held = [r for r in rows if r["agent"] in names and r["state"] != "finished"]
        out.append({"agent": name, "aliases": list(one.aliases), "role": one.role or None, "at": one.at or None, "started": one.started or None,
                    **(with_cards(held) if held else without_cards(names, one.role, ev, flashes, now))})
    return out

def label(r: Row) -> str:
    """An agent by its name, with the names it had, its role and the place it gave, if it announced itself."""
    was = "was %s; " % ", ".join(r["aliases"]) if r["aliases"] else ""
    return "%s (%s%s, %s)" % (r["agent"], was, r["role"], r["at"]) if r["role"] else str(r["agent"])

def card_line(r: Row, h: Row) -> str:
    """One agent and one card of its own in one plain line. A silence still inside the lease is said with its minutes."""
    if h["state"] == "finished":
        return "%s just finished %s, %s minutes ago" % (label(r), h["card"], h["minutes_ago"])
    step = ", step %s of %s: %s" % (h["step"], h["of"], h["note"] or h["doing"] or "") if h.get("step") is not None else ", no flash yet"
    left = ", about %s minutes left" % h["minutes_left"] if h.get("minutes_left") is not None else ""
    what = {"working": "is working on", "blocked": "is blocked on", "stopped": "has stopped on"}[r["state"]]
    tail = ". Blocked: %s" % h["reason"] if h["state"] == "blocked" else ""
    quiet = ". No sign for %s minutes" % h["last_sign_minutes_ago"] if h["state"] == "silent" or r["state"] == "stopped" else ""
    if r["state"] == "stopped":  # what it was doing is over, so the line says what it last said, as p8b watch does
        step, left, quiet = "", "", quiet + (". The last it said: %s" % h["last_words"] if h["last_words"] else ". It left no word why")
    return "%s %s %s (module %s), %s minutes in hand%s%s%s%s" % (label(r), what, h["card"], h["module"], h["minutes_in_hand"], step, left, tail, quiet)

def idle_line(r: Row) -> str:
    """One agent with no card in hand, in one plain line."""
    if r["state"] == "stopped":
        return "%s has stopped: no sign for %s minutes, and no card in hand" % (label(r), r["last_sign_minutes_ago"])
    return "%s is working, with no card in hand. Last sign %s minutes ago" % (label(r), r["last_sign_minutes_ago"])

def agent_lines(s: Row) -> list[tuple[str, Row | None]]:
    """Every agent of the state in plain lines, each with the card it is about. Those that finished longer ago than
    flow.card_minutes share one line, so the list does not grow with the age of the project."""
    out: list[tuple[str, Row | None]] = []
    before: list[str] = []
    for r in s["roster"]:
        cards = [h for h in s["agents"] if h["agent"] in (r["agent"], *r["aliases"]) and h["card"] in r["cards"]]
        if not cards and r["state"] == "finished":
            before.append(label(r))
        out += [(card_line(r, h), h) for h in cards] or ([] if r["state"] == "finished" else [(idle_line(r), None)])
    return out + ([("finished earlier: " + ", ".join(before), None)] if before else [])
