"""The whole live state of a project as one answer: who is working, blocked or just finished, what waits, the faults
and the trunk. It is read from local refs with no network, printed by p8 status, and kept as one file on the board."""
from __future__ import annotations

import json, time

from p8lib.gitio import Args, Json, PROJECT, git, tip
from p8lib.record import Card, Event, FOLLOW, all_cards, events, state_path
from p8lib.record.needs import Need, needs
from p8lib.claim.flags import flags, limit
from p8lib.heliograph import signals

State = dict[str, Json]         # the state as it is written to the board and printed with --json

BUILDS: tuple[str, str] = ("refs/heads/p8-builds", "refs/remotes/origin/p8-builds")  # where a trunk build is recorded

def ago(t: float | None, now: float) -> float | None:
    """The minutes from a time on the record to now."""
    return round((now - t) / 60, 1) if t else None

def reasons(agent: str, since: float, ev: list[Event], found: list[Need], doing: dict[str, Card]) -> list[tuple[float, str]]:
    """What an agent asked for since it took its card and still waits on: each need it recorded that no commit
    has answered, and each module it was refused that another card still holds."""
    out = [(n.t, "its need on %s is unanswered" % (n.path or "no named file")) for n in found
           if n.agent == agent and n.t >= since and n.answered_in is None]
    for e in ev:
        held = e.get("kind") == "extend" and not e.get("granted") and e.get("agent") == agent and float(e.get("t") or 0) >= since
        holder = next((c.get("owner") for c in doing.values() if e.get("module") in c.get("surface", []) and c.get("owner") != agent), None)
        if held and holder:
            out.append((float(e["t"]), "the module %s is held by %s" % (e.get("module"), holder)))
    return sorted(out)

def last_sign(mine: list[Event], waits: list[tuple[float, str]], flash: Json) -> float | None:
    """When an agent was last heard from on its card: its newest event there, the newest thing it asked for, or its flash."""
    seen = [float(e["t"]) for e in mine[-1:] if e.get("t")] + [t for t, _ in waits[-1:]] + [float(t) for t in [flash.get("t")] if t]
    return max(seen, default=None)

def standing(waits: list[tuple[float, str]], last: float | None, now: float) -> str:
    """Which state the record supports for the holder of a card. Blocked: the last thing heard from it was asking for
    what it still waits on, or it waits on something and fell silent. Silent: nothing heard within flow.card_minutes."""
    silent = last is None or (now - last) / 60 > limit()
    if waits and (silent or waits[-1][0] == last):
        return "blocked"
    return "silent" if silent else "working"

def in_hand(cid: str, c: Card, ev: list[Event], flashes: dict[str, Json], found: list[Need], doing: dict[str, Card], now: float) -> State:
    """One card in play with its holder, the step its holder last flashed, and the state the holder is in."""
    agent = str(c.get("owner"))
    flash: Json = flashes.get(agent, {}) if flashes.get(agent, {}).get("card") == cid else {}
    mine = [e for e in ev if e.get("agent") == agent and e.get("card") == cid]
    claimed = next((float(e["t"]) for e in reversed(mine) if e.get("kind") == "claim" and e.get("t")), None)
    waits = reasons(agent, claimed or 0, ev, found, doing)
    last = last_sign(mine, waits, flash)
    return {"agent": agent, "card": cid, "module": c.get("module"), "surface": c.get("surface"), "state": standing(waits, last, now),
            "reason": waits[-1][1] if waits else None, "claimed": claimed, "minutes_in_hand": ago(claimed, now),
            "step": flash.get("step"), "of": flash.get("of"), "note": flash.get("note"),
            "minutes_left": flash.get("minutes_left"), "last_sign_minutes_ago": ago(last, now)}

def finished(ev: list[Event], busy: set[str], now: float) -> list[State]:
    """Each agent that holds nothing now and closed a card within flow.card_minutes: the card and how long ago."""
    last: dict[str, Event] = {str(e.get("agent")): e for e in ev if e.get("kind") == "done" and e.get("agent") and e.get("t")}
    return [{"agent": a, "card": e.get("card"), "state": "finished", "minutes_ago": ago(float(e["t"]), now)}
            for a, e in sorted(last.items()) if a not in busy and (now - float(e["t"])) / 60 <= limit()]

def trunk() -> State:
    """The commit the trunk is at here, and what the last trunk build recorded for this project says, if there is one."""
    head = git("log", "-1", "--format=%H%x00%s", check=False).stdout.strip().split("\x00")
    builds: list[Json] = []
    for ref in BUILDS:
        body = git("log", "-1", "--format=%b", "-F", "--grep", '"project":"%s"' % PROJECT, ref, check=False).stdout.strip()
        builds += [json.loads(body.splitlines()[0])] if body.startswith("{") else []
    last: Json = max(builds, key=lambda b: b.get("t") or 0, default=None)
    return {"commit": head[0] or None, "subject": head[-1] if len(head) > 1 else None,
            "build": {"commit": last.get("commit"), "passed": not last.get("broke"), "t": last.get("t")} if last else None}

def no_sign(held: list[State]) -> list[str]:
    """One fault line for each card in hand whose holder gave no sign within flow.card_minutes and named nothing it waits on."""
    return ["fault line: the card %s is in the hands of %s, with no sign from %s for %s minutes, past the %d of flow.card_minutes. "
            "Nothing says it is being worked on." % (h["card"], h["agent"], h["agent"], "any" if h["last_sign_minutes_ago"] is None
            else "%d" % h["last_sign_minutes_ago"], limit()) for h in held if h["state"] == "silent"]

def state(at: str | None = None) -> State:
    """The whole state, from the board as it stands now or stood at a commit, the signal channel and the trunk."""
    now, at = time.time(), at or tip()
    cards = {k: c for k, c in all_cards(at).items() if c.get("status") != "parked"}
    ev, found, flashes = events(at), needs(at), signals()
    doing = {k: c for k, c in cards.items() if c.get("status") == "doing" and c.get("owner")}
    held = [in_hand(k, c, ev, flashes, found, doing, now) for k, c in sorted(doing.items())]
    free = [n.t for n in found if not n.taken_by]
    return {"project": PROJECT, "written": round(now, 1), "written_at": time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(now)),
            "working": sorted({h["agent"] for h in held if h["state"] == "working"}),
            "agents": held + finished(ev, {h["agent"] for h in held}, now),
            "open_unheld": sorted(k for k, c in cards.items() if c.get("status") == "open"),
            "needs_unclaimed": {"count": len(free), "oldest_minutes": ago(min(free, default=None), now)},
            "faults": flags(cards, found, now) + no_sign(held), "trunk": trunk()}

def written(at: str) -> str:
    """The state file as the board keeps it: the state at the commit of an event, written in that same commit."""
    return json.dumps(state(at), sort_keys=True, indent=1) + "\n"

def agent_line(h: State) -> str:
    """One agent in one plain line: working, blocked, silent or just finished."""
    if h["state"] == "finished":
        return "%s just finished %s, %s minutes ago" % (h["agent"], h["card"], h["minutes_ago"])
    step = ", step %s of %s: %s" % (h["step"], h["of"], h["note"] or "") if h.get("step") is not None else ", no flash yet"
    left = ", about %s minutes left" % h["minutes_left"] if h.get("minutes_left") is not None else ""
    what = {"working": "is working on", "blocked": "is blocked on", "silent": "holds"}[h["state"]]
    tail = {"working": "", "blocked": ". Blocked: %s" % h["reason"],
            "silent": ". No sign for %s minutes" % h["last_sign_minutes_ago"]}[h["state"]]
    return "%s %s %s (module %s), %s minutes in hand%s%s%s" % (h["agent"], what, h["card"], h["module"], h["minutes_in_hand"], step, left, tail)

def lines(s: State) -> list[str]:
    """The state as lines a person can read aloud."""
    build: Json = s["trunk"]["build"]
    said = "no build of the trunk is on record" if not build else "the last trunk build, of %s, %s" % (
        str(build["commit"])[:8], "passed" if build["passed"] else "failed")
    oldest = ", the oldest waiting %s minutes" % s["needs_unclaimed"]["oldest_minutes"] if s["needs_unclaimed"]["count"] else ""
    count = {k: sum(h["state"] == k for h in s["agents"]) for k in ("blocked", "silent", "finished")}
    faults: list[str] = s["faults"]
    return (["%s: %d agents working%s. %d blocked, %d with no sign, %d just finished" % (s["project"], len(s["working"]),
             ": " + ", ".join(s["working"]) if s["working"] else "", count["blocked"], count["silent"], count["finished"])]
            + [agent_line(h) for h in s["agents"]]
            + ["%d open cards with no agent%s" % (len(s["open_unheld"]), ": " + ", ".join(s["open_unheld"]) if s["open_unheld"] else ""),
               "%d unclaimed needs%s" % (s["needs_unclaimed"]["count"], oldest)]
            + faults
            + ["trunk at %s, %s" % (str(s["trunk"]["commit"])[:8], said), "state written %s" % s["written_at"]])

def cmd_status(a: Args) -> None:
    """The whole live state of the project in under a second, from local refs and with no network: each agent as
    working, blocked or just finished, the open cards nobody has, the unclaimed needs, every fault line, the trunk
    and its last build. The same JSON is kept on the board as one file, written in the commit of every event."""
    s = state()
    print(json.dumps(s, sort_keys=True, indent=1) if a.json else "\n".join(lines(s)))

FOLLOW[state_path()] = written  # the board keeps this file in step by itself: nobody writes it and no command has to remember it
