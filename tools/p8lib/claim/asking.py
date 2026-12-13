"""An ask for modules, a claim or an extension, decided and written by the core when the core came with this tool."""
from __future__ import annotations

import os, subprocess, sys, time

from p8lib.gitio import Args, ROOT
from p8lib.record import all_cards
from p8lib.claim.signs import worked_here

TOOLS = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # the folder of the running p8.py
TOP = os.path.dirname(TOOLS)
PLACES = (os.path.join("core", "bin", "p8b"), os.path.join("core", "_build", "install", "default", "bin", "p8b"))

def core() -> str | None:
    """The p8b that came with this tool, found the way the language pack finds the tool: beside it in one tree. A
    release holds it at core/bin/p8b, a checkout that built it at core/_build/install/default/bin/p8b. One on the PATH
    alone is not taken, and neither is one too old to know claim, because then the lease would be decided by a
    builder this tool does not ship with."""
    for place in PLACES:
        found = os.path.join(TOP, place)
        if os.access(found, os.X_OK):
            said = subprocess.run([found, "--help"], capture_output=True, text=True).stdout
            if "\n  claim " in said and "\n  extend " in said:
                return found
    return None

def worked(now: float) -> str:
    """When the scratch space of each card in hand last changed on this machine, which only this tool can see, as
    p8b's --worked reads it."""
    times = [(cid, worked_here(cid, now)) for cid, c in sorted(all_cards().items()) if c.get("status") == "doing"]
    return ",".join("%s=%.3f" % (cid, t) for cid, t in times if t)

def ask(p8b: str, a: Args, words: list[str], later: bool = False) -> str:
    """Ask the core: it syncs the board, decides the lease once, writes each card whose lease ran out and then the
    ask, and says the verdict. What it says is passed on as it is. A refusal ends here with its status, 3 when a
    module is held on a lease that still runs. With later, what a grant says is answered instead of printed."""
    seen = worked(time.time())
    # Every board commit p8b makes carries state.json from this tool's one writer: this interpreter running this
    # p8.py, never a launcher found by a path from the repository root, which an installed p8 does not have.
    tool = ["--state-by", sys.executable, "--state-by", os.path.join(TOOLS, "p8.py")]
    r = subprocess.run([p8b, *words, "--agent", a.agent, "--project", ROOT] + tool + (["--worked", seen] if seen else []),
                       capture_output=True, text=True)
    sys.stderr.write(r.stderr)
    if r.returncode or not later:
        sys.stdout.write(r.stdout)
    if r.returncode:
        sys.exit(r.returncode)
    return r.stdout if later else ""

def lease(a: Args, files: list[str], contracts: list[str] = [], later: bool = False) -> str:
    """Ask the core for a file lease on each file and a contract lease on each module, in one decision: granted when
    no other card holds them, taken over at once from a holder whose lease ran out, refused otherwise, naming who holds
    each and when its lease runs out. Without the core no lease can be decided, so nothing is opened.
    With later, what a grant says is answered for the caller to print after its own lines, and a refusal is said at once."""
    p8b = core()
    if not p8b and (files or contracts):
        sys.exit("p8: no p8b came with this tool, so no lease can be decided and nothing was opened. The lease is the core's one "
                 "decision; build it beside the tool with: dune build --root core")
    if p8b and (files or contracts):
        return ask(p8b, a, ["open", a.card] + [w for f in files for w in ("--file", f)] + [w for m in contracts for w in ("--contract", m)], later)
    return ""

def release(a: Args, files: list[str], why: str) -> None:
    """Give the file leases on these files back, on a commit that took them or a drop."""
    p8b = core()
    if p8b and files:
        ask(p8b, a, ["release", a.card, "--why", why] + [w for f in files for w in ("--file", f)])
