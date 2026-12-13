"""The board as data: the export an interface draws, the retro and the counts."""
from __future__ import annotations

import json, time
from dataclasses import dataclass
from typing import Callable

from p8lib.gitio import Args, Json, PROJECT, now as clock, schematic
from p8lib.record import Card, Event, all_cards, event, events
from p8lib.record.needs import needs, tally
from p8lib.sync import sync
from p8lib.jurisdiction import box_leaks, box_of, in_box, tracked
from p8lib.clauses import Clause, clauses
from p8lib.heliograph import signals
from p8lib.export.landed import Work, where_landed
from p8lib.export.state import cmd_status as cmd_status  # the state file follows the board from the moment the tool is loaded

def cmd_events(a: Args) -> None:
    """The record counted by kind, with the requests, collisions and commit waits."""
    ev = events()
    counts: dict[str, int] = {}
    for e in ev:
        counts[e["kind"]] = counts.get(e["kind"], 0) + 1
    print(json.dumps(counts, sort_keys=True))
    for e in ev:
        if e["kind"] in ("need", "occupied", "unowned_dirty"):
            print(json.dumps(e))
    waits = [e["waited"] for e in ev if e["kind"] == "commit"]
    if waits:
        print("commit lock waits: max %.3fs, total %.3fs over %d commits" % (max(waits), sum(waits), len(waits)))

def cmd_retro(a: Args) -> None:
    """What to bring to the meeting between the supervisor and the agents: everything since the last retro."""
    ev = events()
    last = max([i for i, e in enumerate(ev) if e["kind"] == "retro"], default=-1)
    since = ev[last + 1:]
    groups: list[tuple[str, str, Callable[[Event], str]]] = [
        ("Decisions agents made", "decision", lambda e: "%s: %s. Why: %s" % (e["agent"], e["what"], e["why"])),
        ("Requests outside a box", "need", lambda e: "%s wanted %s. Why: %s" % (e["agent"], e.get("path"), e.get("why") or e.get("text"))),  # p8 say can put a need on the record with its words in text
        ("Cards found occupied", "occupied", lambda e: "%s found %s on %s" % (e["agent"], e.get("holder"), e["card"])),
        ("Boxes drawn too small", "extend", lambda e: "%s asked for the module %s on %s, %s. Why: %s" % (
            e["agent"], e["module"], e["card"], "granted" if e["granted"] else "refused, %s holds it" % e.get("holder"), e["why"])),
        ("Breaks traced", "break_found", lambda e: "commit %s, card %s" % (e["commit"], e.get("card"))),
        ("Settings changed", "setting", lambda e: "%s = %s" % (e["key"], json.dumps(e["value"])))]
    for title, kind, line in groups:
        rows = [line(e) for e in since if e["kind"] == kind]
        print("%s: %d" % (title, len(rows)))
        for r in rows:
            print("  - " + r)
    if a.close:
        event("retro", items=sum(e["kind"] in [g[1] for g in groups] for e in since))
        sync()
        print("retro closed. The next one starts from here.")

def box_overlaps(cards: dict[str, Card]) -> dict[str, list[dict[str, Json]]]:
    """For each card still in play, the other such cards whose boxes take in some of the same files. Each one is a
    collision known in advance. Cards with a surface collide on a module. A pattern box also holds files that do not
    exist yet, so every pattern is tried as a sample path."""
    play = {k: c for k, c in cards.items() if c["status"] != "done"}
    files = tracked() + [p.replace("*", "new") for c in play.values() for p in c.get("box", [])]
    held = {k: ({"module " + m for m in c["surface"]} if "surface" in c else {f for f in files if in_box(f, c)}) for k, c in play.items()}
    return {k: [{"card": o, "owner": play[o].get("owner"), "files": len(held[k] & held[o]), "example": sorted(held[k] & held[o])[0]}
                for o in sorted(play) if o != k and held[k] & held[o]] for k in play}

@dataclass(frozen=True)
class BoardData:
    """What every card view is drawn from: read once for the whole export."""
    schematic: Json
    events: list[Event]
    live_clauses: dict[str, Clause]
    landed: dict[str, Work]
    overlaps: dict[str, list[dict[str, Json]]]
    flashes: dict[str, Json]
    t0: float | None
    needs: dict[str, tuple[int, int]]

    def rel(self, t: float) -> float | None:
        """A time as seconds since the first claim on the board."""
        return round(t - self.t0, 1) if self.t0 is not None else None

def test_runs(module: str, ev: list[Event]) -> dict[str, Json]:
    """How often the tests of a module ran, and how the last run went."""
    tests = [e for e in ev if e["kind"] == "test" and e["module"] == module]
    last = tests[-1] if tests else None
    return {"runs": len(tests), "last_secs": last["secs"] if last else None, "last_passed": (last["rc"] == 0) if last else None}

def typical_minutes(ev: list[Event]) -> float | None:
    """How long a card usually takes here, from the cards already closed: the middle value of claim to done.
    Cards closed within a minute were filled in after the fact and are left out."""
    start: dict[str, float] = {}
    took: list[float] = []
    for e in ev:
        if e["kind"] == "claim":
            start[e["card"]] = e["t"]
        elif e["kind"] == "done" and e.get("card") in start and e["t"] - start[e["card"]] > 60:
            took.append((e["t"] - start[e["card"]]) / 60)
    took.sort()
    return round(took[len(took) // 2], 1) if took else None

def card_progress(cid: str, mine: list[Event], d: BoardData) -> dict[str, Json] | None:
    """Where the holder says the card is: the flash on the signal channel, or failing that the last progress on the record."""
    last = next((f for f in d.flashes.values() if f.get("card") == cid), None) or next((e for e in reversed(mine) if e["kind"] == "progress"), None)
    return {"step": last["step"], "of": last["of"], "note": last.get("note", "")} if last else None

def card_minutes(status: str, mine: list[Event]) -> dict[str, Json]:
    """How long the card has been in hand, how long it took, and how long ago anything happened on it."""
    when: Callable[[str], float | None] = lambda kind: next((e["t"] for e in reversed(mine) if e["kind"] == kind), None)
    claim, done, now = when("claim"), when("done"), clock()
    return {"minutes_in_hand": round((now - claim) / 60, 1) if status == "doing" and claim else None,
            "minutes_taken": round((done - claim) / 60, 1) if done and claim else None,
            "last_activity_minutes_ago": round((now - mine[-1]["t"]) / 60, 1) if mine else None}

def commit_view(e: Event, work: Work | None) -> dict[str, Json]:
    """One recorded commit as main has it now, with the hash it was recorded under. Work main does not hold keeps the
    recorded hash and has no subject."""
    return {"sha": work.short if work else e["commit"], "subject": work.subject if work else "", "files": e["files"], "recorded": e["commit"]}

def card_view(cid: str, c: Card, d: BoardData) -> dict[str, Json]:
    """One card as an interface needs it: who, what, where it sits in the schematic and what it touches."""
    mine = [e for e in d.events if e.get("card") == cid]
    first: Callable[[str], float | None] = lambda kind: next((d.rel(e["t"]) for e in mine if e["kind"] == kind), None)
    module: Json = next((m for m in d.schematic["modules"] if m["id"] == c["module"]), {})
    return {
        "id": cid, "title": c["title"], "module": c["module"], "status": c["status"], "owner": c.get("owner"),
        "progress": card_progress(cid, mine, d), **card_minutes(c["status"], mine),
        "box": box_of(c), "surface": c.get("surface"), "claimed_at": first("claim"), "done_at": first("done"), "layer": module.get("layer"),
        "uses": sorted(y for x, y in d.schematic["arrows"] if x == c["module"]),
        "used_by": sorted(x for x, y in d.schematic["arrows"] if y == c["module"]), "overlaps": d.overlaps.get(cid, []),
        "commits": [commit_view(e, d.landed.get(e["commit"])) for e in mine if e["kind"] == "commit"],
        "clauses": sorted(k for k in d.live_clauses if k.startswith(module.get("prefix", "?") + "-")),
        "tests": test_runs(c["module"], d.events),
        "needs": {"attached": d.needs.get(cid, (0, 0))[0], "answered": d.needs.get(cid, (0, 0))[1]},
    }

def agents_view(cards: dict[str, Card]) -> list[dict[str, Json]]:
    """Each agent that holds a card, with the cards it is working on now."""
    holders: dict[str, list[Card]] = {}
    for c in cards.values():
        if c.get("owner"):
            holders.setdefault(c["owner"], []).append(c)
    return [{"name": n, "cards": [c["id"] for c in cs if c["status"] == "doing"], "working": any(c["status"] == "doing" for c in cs)}
            for n, cs in sorted(holders.items())]

def measures(d: BoardData) -> dict[str, Json]:
    """The numbers the process is judged by, counted from the record."""
    count: Callable[[str], int] = lambda kind: sum(e["kind"] == kind for e in d.events)
    waits = [e["waited"] for e in d.events if e["kind"] == "commit"]
    return {"leaks": len(box_leaks()[1]), "requests_outside_box": count("need"),
            "occupied": count("occupied"), "max_commit_wait_secs": max(waits) if waits else 0,
            "live_clauses": len(d.live_clauses), "decisions": count("decision"), "surface_extensions": count("extend"),
            "known_overlaps": sum(len(v) for v in d.overlaps.values()) // 2}

WORDS: dict[str, str] = {"claim": "claimed", "commit": "committed", "done": "closed", "need": "asked for something outside the box on",
                         "occupied": "found someone already on", "decision": "decided something on their own"}

def cmd_export_board(a: Args) -> None:
    """Everything an interface needs to draw the board, as JSON on stdout."""
    sync()
    ev = events()
    cards = {k: c for k, c in all_cards().items() if c["status"] != "parked"}
    claims = [e["t"] for e in ev if e["kind"] == "claim"]
    d = BoardData(schematic(), ev, clauses()[0], where_landed(ev), box_overlaps(cards), signals(), min(claims) if claims else None, tally(needs()))
    print(json.dumps({
        "project": PROJECT, "generated": time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime(clock())),
        "columns": [{"status": "open", "name": "Open"}, {"status": "doing", "name": "In progress"}, {"status": "done", "name": "Done"}],
        "cards": [card_view(cid, c, d) for cid, c in sorted(cards.items())],
        "agents": agents_view(cards),
        "measures": measures(d),
        "typical_card_minutes": typical_minutes(ev),
        "activity": [{"at": d.rel(e["t"]), "agent": e["agent"], "what": WORDS[e["kind"]], "card": e.get("card")}
                     for e in ev if e["kind"] in WORDS],
    }, indent=1))
