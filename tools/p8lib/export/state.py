"""The whole live state of a project as one answer: who is working, blocked, finished or stopped, what waits, the faults
and the trunk. It is read from local refs with no network, printed by p8 status, and kept as one file on the board."""
from __future__ import annotations

import json, sys, time

from p8lib.gitio import Args, Json, PROJECT, git, now as clock, tip
from p8lib.record import Card, Event, FOLLOW, all_cards, state_path
from p8lib.settings import cores, setting
from p8lib.claim.flags import flags
from p8lib.claim.waits import Waits, installed, waits, waits_now
from p8lib.delivery.ground import ground

State = dict[str, Json]         # the state as it is written to the board and printed with --json

BUILDS: tuple[str, str] = ("refs/heads/p8-builds", "refs/remotes/origin/p8-builds")  # where a trunk build is recorded

MOVES: tuple[str, ...] = ("put", "commit", "taken_back", "follow", "in_place")  # the events after which the shared folder may
# differ from what was read before them, so the state they leave reads it again. Any other event is given the read kept
# at the same trunk commit and index, and starts no git status, ls-files or hash-object.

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

def oversubscribed(working: list[str], serves: int) -> list[str]:
    """The fault line for a machine with more agents on it than it can serve: every wall-clock figure read off this
    project is that much longer than the processor time it stands for, so no figure in minutes means anything."""
    if len(working) <= serves:
        return []
    return ["fault line: %d agents are working and this machine can serve %d. Every wall-clock figure is %d/%d times "
            "its processor time. Park a card or raise flow.agents." % (len(working), serves, len(working), serves)]

def state(at: str | None = None, changed: dict[str, str] | None = None, added: Event | None = None, *, said: Waits) -> State:
    """The whole state, from the board as it stands now or stood at a commit, with the files and the event of a board
    commit that is not made yet read on top of it, and the trunk. The shared folder is read again for p8 status and for
    an event that may have moved it, and otherwise taken as it was last read here.
    said is what the core says of it: what waits, and every agent in its one state."""
    now, at = clock(), at or tip()
    cards = {k: c for k, c in all_cards(at, changed).items() if c.get("status") != "parked"}
    free = [n.t for n in said.needs if n.unclaimed]
    working = [r["agent"] for r in said.roster if r["state"] == "working"]
    serves: int = setting("flow.agents")
    return {"project": PROJECT, "written": round(now, 1), "written_at": time.strftime("%Y-%m-%d %H:%M:%S UTC", time.gmtime(now)),
            "working": working, "serves": serves, "processors": cores(),
            "agents": said.agents, "roster": said.roster,
            "open_cards": sorted(k for k, c in cards.items() if c.get("status") == "open"), "open_unheld": said.idle,
            "needs_unclaimed": {"count": len(free), "oldest_minutes": round((now - min(free)) / 60, 1) if free else None},
            "faults": flags(cards, said.needs, now, said.idle, ground(added is None or added.get("kind") in MOVES)) + said.no_sign + oversubscribed(working, serves), "trunk": trunk()}

def written(parent: str | None, files: dict[str, str], event: Event) -> str:
    """The state file as the board keeps it: the state the event leaves the board in, worked out from the commit the
    event is made on and the event itself, and written in that same commit. It needs no commit of its own. Where no p8b
    here can say what waits, the installed release writes it, and without one it stays as the commit before has it."""
    said = waits(parent, files, event)
    if said:
        return json.dumps(state(parent, files, event, said=said), sort_keys=True, indent=1) + "\n"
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

def lines(s: State, said: Waits) -> list[str]:
    """The state as lines a person can read aloud, those about the agents as the core says them."""
    build: Json = s["trunk"]["build"]
    last = "no build of the trunk is on record" if not build else "the last trunk build, of %s, %s" % (
        str(build["commit"])[:8], "passed" if build["passed"] else "failed")
    oldest = ", the oldest waiting %s minutes" % s["needs_unclaimed"]["oldest_minutes"] if s["needs_unclaimed"]["count"] else ""
    faults: list[str] = s["faults"]
    return ([machine_line(s)]
            + [line for pair in said.lines for line in pair if line]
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
    print(json.dumps(s, sort_keys=True, indent=1) if a.json else "\n".join(lines(s, said)))

def cmd_state_file(a: Args) -> None:
    """The state file a board commit not made yet must carry, printed: worked out from the commit it is made on
    (--parent, none for a first commit), the files it changes (--changed path=blob) and its event, one line of JSON on
    stdin. How p8b writes the same state.json in its own board commits as this tool does, from the one writer."""
    files = dict(c.split("=", 1) for c in a.changed)
    sys.stdout.write(written(a.parent, files, json.loads(sys.stdin.read())))

FOLLOW[state_path()] = written  # the board keeps this file in step by itself: nobody writes it and no command has to remember it
