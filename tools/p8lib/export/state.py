"""The whole live state of a project as one answer: who is working, blocked, finished or stopped, what waits, the faults
and the trunk. It is read from local refs with no network, printed by p8 status, and kept as one file on the board."""
from __future__ import annotations

import json, sys, time

from p8lib.gitio import Args, Json, PROJECT, git, now as clock, tip
from p8lib.record import Card, Event, FOLLOW, all_cards, events, state_path
from p8lib.record.needs import Need, needs
from p8lib.settings import cores, setting
from p8lib.claim.flags import flags, limit
from p8lib.claim.signs import worked_here
from p8lib.claim.waits import Waits, installed, waits, waits_now
from p8lib.delivery.ground import ground
from p8lib.heliograph import signals
from p8lib.heliograph.roster import by_name
from p8lib.export.agents import agent_lines, current, roster_view

State = dict[str, Json]         # the state as it is written to the board and printed with --json

BUILDS: tuple[str, str] = ("refs/heads/p8-builds", "refs/remotes/origin/p8-builds")  # where a trunk build is recorded

MOVES: tuple[str, ...] = ("put", "commit", "taken_back", "follow", "in_place")  # the events after which the shared folder may
# differ from what was read before them, so the state they leave reads it again. Any other event is given the read kept
# at the same trunk commit and index, and starts no git status, ls-files or hash-object.

RUNS: tuple[str, str, str] = ("test", "verified", "taken_back")  # the events a run of the tool records, each with the processor seconds it spent

def ago(t: float | None, now: float) -> float | None:
    """The minutes from a time on the record to now."""
    return round((now - t) / 60, 1) if t else None

def held_by(doing: dict[str, Card], agent: str, column: str, thing: str) -> str | None:
    """Who holds a file or a contract on a card in hand, by the card's column for it, when that is not the agent."""
    return next((c.get("owner") for c in doing.values() if thing in (c.get(column) or []) and c.get("owner") != agent), None)

def refused(e: Event, agent: str, doing: dict[str, Card]) -> str | None:
    """What a refused open or put still waits on: the file or contract it asked for, while another card holds it."""
    if e.get("kind") != "occupied" or e.get("agent") != agent:
        return None
    path, module = e.get("path"), e.get("module")
    holder = held_by(doing, agent, "files", str(path)) if path else held_by(doing, agent, "contract", str(module)) if module else None
    if not holder:
        return None
    return "the file %s is held by %s" % (path, holder) if path else "the contract of %s is held by %s" % (module, holder)

def reasons(agent: str, since: float, ev: list[Event], found: list[Need], doing: dict[str, Card]) -> list[tuple[float, str]]:
    """What an agent asked for since it took its card and still waits on: each need it recorded that is neither
    answered nor closed, and each file or contract it was refused that another card still holds. An extension is never
    refused: a module is where a card may work, and only its files and its contract are held. A refusal before the
    agent's latest granted lease no longer blocks it: it went on with other work."""
    out = [(n.t, "its need on %s is unanswered" % (n.path or "no named file")) for n in found
           if n.agent == agent and n.t >= since and not n.settled]
    moved = max([float(e.get("t") or 0) for e in ev if e.get("kind") == "lease" and e.get("agent") == agent] + [since])
    waits = [(float(e["t"]), refused(e, agent, doing)) for e in ev if float(e.get("t") or 0) >= moved]
    return sorted(out + [(t, r) for t, r in waits if r])

def last_sign(mine: list[Event], waits: list[tuple[float, str]], flash: Json, here: float | None) -> float | None:
    """When an agent was last heard from on its card: its newest event there, the newest thing it asked for,
    its flash, or here: when its scratch space on this machine last changed."""
    seen = [float(e["t"]) for e in mine[-1:] if e.get("t")] + [t for t, _ in waits[-1:]] + [float(t) for t in (flash.get("t"), here) if t]
    return max(seen, default=None)

def standing(waits: list[tuple[float, str]], last: float | None, now: float) -> str:
    """What the record says of one card in hand, which agents.py makes the one state of its holder. Blocked: the last thing heard from it was asking for
    what it still waits on, or it waits on something and fell silent. Silent: nothing heard within flow.card_minutes."""
    silent = last is None or (now - last) / 60 > limit()
    if waits and (silent or waits[-1][0] == last):
        return "blocked"
    return "silent" if silent else "working"

def runs_on(cid: str, agent: str, ev: list[Event], claimed: float | None, end: float) -> list[Event]:
    """The runs of the tool whose processor seconds belong to one card: the ones that name it, and the ones that name
    no card but were made by its holder while the card was in hand."""
    every = [e for e in ev if e.get("kind") in RUNS and e.get("t")]
    mine = [e for e in every if e.get("card") == cid]
    if claimed is None:
        return mine
    return mine + [e for e in every if not e.get("card") and e.get("agent") == agent and claimed <= float(e["t"]) <= end]

def spent(cid: str, agent: str, ev: list[Event], claimed: float | None, end: float) -> State:
    """Where the minutes of one card went. staffed is from the card being opened to its claim, machine is the
    processor seconds of the runs made on it and the seconds its commits waited for another agent's lock, and worked
    is the rest of the time it was in hand, so in_hand is staffed plus machine plus worked."""
    mine = [e for e in ev if e.get("card") == cid]
    opened = next((float(e["t"]) for e in mine if e.get("kind") in ("open", "rebox") and e.get("t")), None)
    machine = (sum(float(e.get("secs") or 0) for e in runs_on(cid, agent, ev, claimed, end))
               + sum(float(e.get("waited") or 0) for e in mine if e.get("kind") == "commit"))
    hand = end - claimed if claimed is not None else 0.0
    staffed = round((claimed - opened) / 60, 1) if claimed is not None and opened is not None else None
    return {"staffed": staffed, "machine": round(machine / 60, 1), "worked": round((hand - machine) / 60, 1)}

def in_hand(cid: str, c: Card, ev: list[Event], flashes: dict[str, Json], found: list[Need], doing: dict[str, Card], now: float, words: str | None) -> State:
    """One card in play with its holder, the step its holder last flashed, its last words and the state the holder is in."""
    agent = str(c.get("owner"))
    flash: Json = flashes.get(agent, {}) if flashes.get(agent, {}).get("card") == cid else {}
    mine = [e for e in ev if e.get("agent") == agent and e.get("card") == cid]
    claimed = next((float(e["t"]) for e in reversed(mine) if e.get("kind") == "claim" and e.get("t")), None)
    waits = reasons(agent, claimed or 0, ev, found, doing)
    last = last_sign(mine, waits, flash, worked_here(cid, now))
    return {"agent": agent, "card": cid, "module": c.get("module"), "surface": c.get("surface"), "state": standing(waits, last, now),
            "reason": waits[-1][1] if waits else None, "claimed": claimed, "minutes_in_hand": ago(claimed, now),
            "step": flash.get("step"), "of": flash.get("of"), "note": flash.get("note"),
            "doing": flash.get("doing"), "last_words": words,
            "minutes_left": flash.get("minutes_left"), "last_sign_minutes_ago": ago(last, now),
            **spent(cid, agent, ev, claimed, now)}

def closed_card(a: str, e: Event, ev: list[Event], now: float) -> State:
    """One agent that just closed a card: the card, how long ago, how long it was in hand and where those minutes went."""
    cid, done = str(e.get("card")), float(e["t"])
    claimed = next((float(x["t"]) for x in reversed(ev) if x.get("kind") == "claim" and x.get("card") == cid and x.get("t")), None)
    return {"agent": a, "card": cid, "state": "finished", "minutes_ago": ago(done, now),
            "minutes_in_hand": ago(claimed, done), **spent(cid, a, ev, claimed, done)}

def finished(ev: list[Event], busy: set[str], now: float) -> list[State]:
    """Each agent that holds nothing now and closed a card within flow.card_minutes: the card and how long ago."""
    named = by_name(ev)
    last: dict[str, Event] = {current(named, str(e.get("agent"))): e for e in ev if e.get("kind") == "done" and e.get("agent") and e.get("t")}
    return [closed_card(a, e, ev, now)
            for a, e in sorted(last.items()) if a not in {current(named, b) for b in busy} and (now - float(e["t"])) / 60 <= limit()]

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
            "Nothing says it is being worked on. Edits in a scratch space are seen only on the machine they are made on." % (h["card"], h["agent"], h["agent"], "any" if h["last_sign_minutes_ago"] is None
            else "%d" % h["last_sign_minutes_ago"], limit()) for h in held if h["state"] == "silent"]

def oversubscribed(working: list[str], serves: int) -> list[str]:
    """The fault line for a machine with more agents on it than it can serve: every wall-clock figure read off this
    project is that much longer than the processor time it stands for, so no figure in minutes means anything."""
    if len(working) <= serves:
        return []
    return ["fault line: %d agents are working and this machine can serve %d. Every wall-clock figure is %d/%d times "
            "its processor time. Park a card or raise flow.agents." % (len(working), serves, len(working), serves)]

def state(at: str | None = None, changed: dict[str, str] | None = None, added: Event | None = None, said: Waits = Waits()) -> State:
    """The whole state, from the board as it stands now or stood at a commit, with the files and the event of a board
    commit that is not made yet read on top of it, the signal channel and the trunk. The shared folder is read again
    for p8 status and for an event that may have moved it, and otherwise taken as it was last read here.
    said is what the core says waits there; without it nobody is said to."""
    now, at = clock(), at or tip()
    cards = {k: c for k, c in all_cards(at, changed).items() if c.get("status") != "parked"}
    ev, found, flashes = events(at, added), needs(at, changed, added), signals()
    doing = {k: c for k, c in cards.items() if c.get("status") == "doing" and c.get("owner")}
    held = [in_hand(k, c, ev, flashes, found, doing, now, said.words.get(k)) for k, c in sorted(doing.items())]
    free = [n.t for n in found if not n.taken_by]
    rows = held + finished(ev, {h["agent"] for h in held}, now)
    roster = roster_view(rows, ev, flashes, now)
    working = [r["agent"] for r in roster if r["state"] == "working"]
    serves: int = setting("flow.agents")
    return {"project": PROJECT, "written": round(now, 1), "written_at": time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(now)),
            "working": working, "serves": serves, "processors": cores(),
            "agents": rows, "roster": roster,
            "open_cards": sorted(k for k, c in cards.items() if c.get("status") == "open"), "open_unheld": said.idle,
            "needs_unclaimed": {"count": len(free), "oldest_minutes": ago(min(free, default=None), now)},
            "faults": flags(cards, found, now, said.idle, ground(added is None or added.get("kind") in MOVES)) + no_sign(held) + oversubscribed(working, serves), "trunk": trunk()}

def written(parent: str | None, files: dict[str, str], event: Event) -> str:
    """The state file as the board keeps it: the state the event leaves the board in, worked out from the commit the
    event is made on and the event itself, and written in that same commit. It needs no commit of its own. Where no p8b
    here can say what waits, the installed release writes it, and without one it stays as the commit before has it."""
    said = waits(parent, files, event)
    if said:
        return json.dumps(state(parent, files, event, said), sort_keys=True, indent=1) + "\n"
    r = installed(["state-file"] + (["--parent", parent] if parent else []) + ["--changed"] + ["%s=%s" % f for f in files.items()], json.dumps(event))
    if r and not r.returncode:
        return r.stdout
    return git("cat-file", "-p", "%s:%s" % (parent, state_path()), check=False).stdout or "{}\n"

def machine_line(s: State) -> str:
    """The work and the machine under it: a wall-clock figure anywhere below is only worth reading when this machine
    is serving no more agents than it has processors."""
    count = {k: sum(r["state"] == k for r in s["roster"]) for k in ("blocked", "stopped", "finished")}
    return "%s: %d agents working of %d the machine can serve (%d processors)%s. %d blocked, %d stopped, %d finished" % (
        s["project"], len(s["working"]), s["serves"], s["processors"],
        ": " + ", ".join(s["working"]) if s["working"] else "", count["blocked"], count["stopped"], count["finished"])

def spent_line(h: State) -> str:
    """Where one card's minutes went, read off the record and not guessed."""
    return "  %s: in hand %s = staffed %s + machine %s + worked %s minutes" % (
        h["card"], h.get("minutes_in_hand"), h["staffed"], h["machine"], h["worked"])

def lines(s: State) -> list[str]:
    """The state as lines a person can read aloud."""
    build: Json = s["trunk"]["build"]
    last = "no build of the trunk is on record" if not build else "the last trunk build, of %s, %s" % (
        str(build["commit"])[:8], "passed" if build["passed"] else "failed")
    oldest = ", the oldest waiting %s minutes" % s["needs_unclaimed"]["oldest_minutes"] if s["needs_unclaimed"]["count"] else ""
    faults: list[str] = s["faults"]
    return ([machine_line(s)]
            + [line for said, h in agent_lines(s) for line in ([said, spent_line(h)] if h else [said])]
            + ["%d open cards with no agent%s" % (len(s["open_unheld"]), ": " + ", ".join(s["open_unheld"]) if s["open_unheld"] else ""),
               "%d unclaimed needs%s" % (s["needs_unclaimed"]["count"], oldest)]
            + faults
            + ["trunk at %s, %s" % (str(s["trunk"]["commit"])[:8], last), "state written %s" % s["written_at"]])

def cmd_status(a: Args) -> None:
    """The whole live state of the project in under a second, from local refs and with no network: each agent as
    working, blocked, finished or stopped, the open cards nobody took in time, the unclaimed needs, every fault line, the trunk
    and its last build. The same JSON is kept on the board as one file, written in the commit of every event, all but
    the fault lines of done cards whose commit never reached origin's trunk: those say what this clone holds."""
    said = waits_now(["status"] + ["--json"] * bool(a.json))
    s = state(said=said)
    s["faults"] += said.undelivered
    print(json.dumps(s, sort_keys=True, indent=1) if a.json else "\n".join(lines(s)))

def cmd_state_file(a: Args) -> None:
    """The state file a board commit not made yet must carry, printed: worked out from the commit it is made on
    (--parent, none for a first commit), the files it changes (--changed path=blob) and its event, one line of JSON on
    stdin. How p8b writes the same state.json in its own board commits as this tool does, from the one writer."""
    files = dict(c.split("=", 1) for c in a.changed)
    sys.stdout.write(written(a.parent, files, json.loads(sys.stdin.read())))

FOLLOW[state_path()] = written  # the board keeps this file in step by itself: nobody writes it and no command has to remember it
