"""What waits on somebody, asked of the core: the open cards nobody took, the finished work that never landed and the last
words of who holds a card. p8b watch tells the coordinator by the same rules. Where this tool has no p8b to ask, the
release installed on this machine answers for it."""
from __future__ import annotations

import json, os, shutil, subprocess, sys
from dataclasses import dataclass, field

from p8lib.gitio import ROOT, tip
from p8lib.check import BUILD_IT, core_says
from p8lib.record import Event

RELEASED = os.path.expanduser("~/.local/bin/p8")  # where core/ci/install.sh puts p8 unless it is told another place

HANDED_ON = "P8_HANDED_ON"  # set for the p8 that was asked in this one's place, so none hands the question on again

@dataclass
class Waits:
    """What the core said waits, or nothing where nobody could be asked."""
    idle: list[str] = field(default_factory=list)          # the open cards an agent could have taken for longer than flow.card_minutes
    words: dict[str, str] = field(default_factory=dict)    # by card in hand, the last its holder itself said of it
    undelivered: list[str] = field(default_factory=list)   # the fault lines of done cards that origin's trunk does not hold

def waits(at: str | None, changed: dict[str, str] | None = None, added: Event | None = None, undelivered: bool = False) -> Waits | None:
    """What waits at a board commit, with the files and the event of one not made yet read on top of it. None when no p8b
    here can say."""
    words = ["waits"] + (["--at", at] if at else []) + [w for path, sha in (changed or {}).items() for w in ("--changed", "%s=%s" % (path, sha))]
    r = core_says(words + ["--event"] * bool(added) + ["--undelivered"] * undelivered, json.dumps(added) if added else None)
    if r is None or r.returncode:
        sys.stderr.write(r.stderr if r else "")
        return None
    return Waits(**json.loads(r.stdout))

def installed(words: list[str], given: str = "") -> "subprocess.CompletedProcess[str] | None":
    """What the p8 installed on this machine answers to the same command, or None when there is none or it was asked
    already. An agent's PATH is often a short one, so it is also looked for where a release installs itself."""
    p8 = None if os.environ.get(HANDED_ON) else shutil.which("p8") or shutil.which(RELEASED)
    return subprocess.run([p8, *words], cwd=ROOT, capture_output=True, text=True, input=given, env=dict(os.environ, **{HANDED_ON: "1"})) if p8 else None

def waits_now(command: list[str]) -> Waits:
    """What waits on the board as it stands, for a command that prints it. Where no p8b here can say, the installed
    release answers the whole command in its own words and the command ends with it, or one line says what to do."""
    said = waits(tip(), undelivered=True)
    if said:
        return said
    r = installed(command)
    if r is None:
        sys.exit("p8: no p8b that runs here and knows this tool's questions came with it, and no release of p8 is installed to ask instead. " + BUILD_IT)
    print("p8: no p8b came with this tool that runs here, so the installed release answers", file=sys.stderr)
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    sys.exit(r.returncode)
