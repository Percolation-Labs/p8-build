"""An ask for a card or a module, a claim or an extension, decided and written by the core when the core came with this tool."""
from __future__ import annotations

import os, subprocess, sys, time

from p8lib.gitio import Args, ENTRY, ROOT, RUNNING
from p8lib.gitio.home import builds
from p8lib.record import all_cards
from p8lib.claim.signs import worked_here

def core() -> str | None:
    """The p8b that came with this tool, found the way the language pack finds the tool: beside it in one tree. A
    release holds it at core/bin/p8b, a checkout that built it at core/_build/install/default/bin/p8b, and the copy of
    the trunk's tool uses the one kept for its core, else that of the shared folder. One on the PATH
    alone is not taken, and neither is one too old to know every ask this tool makes (claim, extend, open, release,
    who), because then the lease would be decided by a builder this tool does not ship with, nor one built for
    another machine, as a container on the same folder leaves it."""
    for found in builds(RUNNING):
        if os.access(found, os.X_OK):
            try:
                said = subprocess.run([found, "--help"], capture_output=True, text=True).stdout
            except OSError:
                continue
            if all("\n  %s " % word in said for word in ("claim", "extend", "open", "release", "who")):
                return found
    return None

def worked(now: float) -> str:
    """When the scratch space of each card in hand last changed on this machine, which only this tool can see, as
    p8b's --worked reads it."""
    times = [(cid, worked_here(cid, now)) for cid, c in sorted(all_cards().items()) if c.get("status") == "doing"]
    return ",".join("%s=%.3f" % (cid, t) for cid, t in times if t)

def ask(p8b: str, a: Args, words: list[str]) -> None:
    """Ask the core: it syncs the board, decides the lease once, writes each card whose lease ran out and then the
    ask, and says the verdict. What it says is passed on as it is. A refusal ends here with its status, 3 when a
    module is held on a lease that still runs."""
    seen = worked(time.time())
    tool = ["--tool", ENTRY]  # whose guard a push of the board leaves out
    r = subprocess.run([p8b, *words, "--agent", a.agent, "--project", ROOT] + tool + (["--worked", seen] if seen else []),
                       capture_output=True, text=True)
    sys.stderr.write(r.stderr)
    sys.stdout.write(r.stdout)
    if r.returncode:
        sys.exit(r.returncode)
