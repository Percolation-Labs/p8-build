"""What waits on somebody and who is at work, asked of the core: the open cards nobody took, the finished work that never
landed, the needs and the one state of every agent. p8b watch tells the coordinator by the same rules. Where this tool
has no p8b to ask, the release installed on this machine answers for it."""
from __future__ import annotations

import json, os, subprocess, sys
from dataclasses import dataclass, field, fields
from typing import NoReturn, Type, TypeVar

from p8lib.gitio import Json, ROOT, home, now, tip
from p8lib.check import BUILD_IT, core_says
from p8lib.claim.asking import worked
from p8lib.record import Event

HANDED_ON = "P8_HANDED_ON"  # set for the p8 that was asked in this one's place, so none hands the question on again

@dataclass(frozen=True)
class Need:
    """One need as the core judges it on the record now: who asked, who took it, what answered it and whether anybody still waits."""
    id: str
    key: str                    # its name in the board's file of takes
    agent: str
    path: str | None
    why: str
    t: float
    taken_by: str | None
    card: str | None            # the card it was taken onto
    state: str                  # where it stands, in words
    settled: bool               # a commit answered it, or it was closed
    waited_on: bool             # not settled, and who asked neither got the file since nor finished
    unclaimed: bool             # waited on, and nobody took it

@dataclass
class Waits:
    """What the core said waits, or nothing where nobody could be asked."""
    idle: list[str] = field(default_factory=list)          # the open cards an agent could have taken for longer than flow.card_minutes
    faults: list[str] = field(default_factory=list)        # every other fault line of the board, the shared folder and the trunk
    undelivered: list[str] = field(default_factory=list)   # the fault lines of done cards that origin's trunk does not hold
    needs: list[Need] = field(default_factory=list)        # every need on the record, oldest first
    agents: list[dict[str, Json]] = field(default_factory=list)   # each card in hand with its holder, then each agent that just closed one
    roster: list[dict[str, Json]] = field(default_factory=list)   # each agent once, in its one state
    lines: list[tuple[str, str | None]] = field(default_factory=list)  # the roster in plain lines, each with where the minutes of its card went
    no_sign: list[str] = field(default_factory=list)       # the fault lines of cards whose holder gave no sign

Row = TypeVar("Row", Need, Waits)

def row(kind: Type[Row], said: Json) -> Row:
    """What the core said, by the names this tool knows. A newer p8b may say more, and that is passed over."""
    return kind(**{f.name: said[f.name] for f in fields(kind) if f.name in said})

def waits(at: str | None, changed: dict[str, str] | None = None, added: Event | None = None, undelivered: bool = False) -> Waits | None:
    """What waits at a board commit, with the files and the event of one not made yet read on top of it. None when no p8b
    here can say."""
    words = ["waits", "--needs", "--faults", "--agents", "--worked", worked(now())] + (["--at", at] if at else []) + [w for path, sha in (changed or {}).items() for w in ("--changed", "%s=%s" % (path, sha))]
    r = core_says(words + ["--event"] * bool(added) + ["--undelivered"] * undelivered, json.dumps(added) if added else None, or_installed=True)
    if r is None or r.returncode:
        sys.stderr.write(r.stderr if r else "")
        return None
    said = json.loads(r.stdout)
    return row(Waits, {**said, "needs": [row(Need, n) for n in said["needs"]]})

def installed(words: list[str], given: str = "") -> "subprocess.CompletedProcess[str] | None":
    """What the p8 installed on this machine answers to the same command, or None when there is none or it was asked
    already."""
    p8 = None if os.environ.get(HANDED_ON) else home.installed("p8")
    return subprocess.run([p8, *words], cwd=ROOT, capture_output=True, text=True, input=given, env=dict(os.environ, **{HANDED_ON: "1"})) if p8 else None

def passed_on(r: "subprocess.CompletedProcess[str]") -> NoReturn:
    """End a command with what another program answered to it, word for word."""
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    sys.exit(r.returncode)

def installed_answers(command: list[str]) -> NoReturn:
    """End a command this tool can ask nobody about: the installed release answers the whole of it in its own words, or
    one line says what to do."""
    r = installed(command)
    if r is None:
        sys.exit("p8: no p8b that runs here and knows this tool's questions came with it, and no release of p8 is installed to ask instead. " + BUILD_IT)
    print("p8: no p8b came with this tool that runs here, so the installed release answers", file=sys.stderr)
    passed_on(r)

def waits_now(command: list[str]) -> Waits:
    """What waits on the board as it stands, for a command that prints it."""
    return waits(tip(), undelivered=True) or installed_answers(command)

def needs_now() -> list[Need]:
    """Every need on the record, oldest first, for the command that runs."""
    said = waits(tip())
    return said.needs if said else installed_answers(sys.argv[1:])

def tally(found: list[Need]) -> dict[str, tuple[int, int]]:
    """For each card, how many needs are attached to it and how many of those are answered or closed."""
    out: dict[str, tuple[int, int]] = {}
    for n in found:
        if n.card:
            had = out.get(n.card, (0, 0))
            out[n.card] = (had[0] + 1, had[1] + n.settled)
    return out
