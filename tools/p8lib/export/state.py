"""The whole live state of a project, as the core reads it: p8 status prints it, and every board commit this tool makes
carries it as state.json, as every commit the core makes does."""
from __future__ import annotations

import json, time

from p8lib.gitio import Args, git
from p8lib.record import Event, FOLLOW, state_path
from p8lib.check import core_says
from p8lib.claim.asking import worked
from p8lib.sync import sync
from p8lib.claim.board import card_lines, parked_lines
from p8lib.claim.waits import installed, installed_answers, passed_on, waits_now

def by_the_core(parent: str | None, files: dict[str, str], event: Event) -> str | None:
    """The state file as the p8b that came with this tool, or else the installed one, writes it; None when none can."""
    seen = worked(time.time())
    words = ["status", "--file"] + (["--at", parent] if parent else []) + [w for f in files.items() for w in ("--changed", "%s=%s" % f)]
    r = core_says(words + (["--worked", seen] if seen else []), json.dumps(event), or_installed=True)
    return r.stdout if r and not r.returncode else None

def written(parent: str | None, files: dict[str, str], event: Event) -> str:
    """The state file the commit of an event carries: the state it leaves, worked out by the core from the commit the
    event is made on, its files and the event itself. Where no p8b here can, the installed release writes it, and
    without one it stays as the commit before has it."""
    said = by_the_core(parent, files, event)
    if said is not None:
        return said
    r = installed(["state-file"] + (["--parent", parent] if parent else []) + ["--changed"] + ["%s=%s" % f for f in files.items()], json.dumps(event))
    if r and not r.returncode:
        return r.stdout
    return git("cat-file", "-p", "%s:%s" % (parent, state_path()), check=False).stdout or "{}\n"

def cmd_status(a: Args) -> None:
    """The whole live state of the project in under a second, from local refs and with no network: each agent as
    working, blocked, finished or stopped, the open cards nobody took in time, the unclaimed needs, every fault line, the trunk
    and its last build. The same JSON is kept on the board as one file, written in the commit of every event, all but
    the fault lines of done cards whose commit never reached origin's trunk: those say what this clone holds.
    With --cards the cards on the board come first, and --all lists the finished ones too; --parked gives only the
    cards on the roadmap, each with why it waits."""
    if a.parked:
        print("\n".join(parked_lines()))  # read off the board alone, so it needs no p8b
        return
    if a.cards and not a.json:
        sync()  # the cards are what the board says now, as everyone's clone has it
        print("\n".join(card_lines(waits_now(["status", "--cards"] + ["--all"] * bool(a.all)), a.all)), flush=True)
    seen = worked(time.time())
    words = ["status"] + ["--json"] * bool(a.json)
    r = core_says(words + (["--worked", seen] if seen else []), or_installed=True)
    passed_on(r) if r else installed_answers(words)

FOLLOW[state_path()] = written  # the board keeps this file in step by itself: nobody writes it and no command has to remember it
