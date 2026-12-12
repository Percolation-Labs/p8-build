"""The cheapest point of a commit: what can fail without a build is asked before the commit is made. [PHIL-22]

A cap, a boundary, a file over its size and a function too long are read from the files as they stand. Asking
before the commit is written costs one run of the check and nothing else, where asking after costs a commit
object, a moved ref, a board event, a held lock and a take-back, for a judgement worth none of it.
"""
from __future__ import annotations

import os, subprocess, sys

from p8lib.gitio import Args, ENTRY, ROOT
from p8lib.delivery.cheap import about, tool_is_committed
from p8lib.settings import setting

def verifying(a: Args) -> bool:
    """Whether this commit is verified at all: what the command said, or else the setting verify.on_commit."""
    return bool(setting("verify.on_commit") if a.verify is None else a.verify)

def judged_cheaply(mine: list[str]) -> list[str]:
    """What the schematic check says about the files a commit is about to take, read from the folder in milliseconds.
    It is the judgement p8lib.delivery.cheap makes on a commit, asked before there is one. An uncommitted tool judges
    nobody's commit, as it does there: that is the clean copy's own tool's job."""
    if not tool_is_committed():
        return []
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
    r = subprocess.run([sys.executable, "-B", ENTRY, "check"], cwd=ROOT, capture_output=True, text=True, env=env)
    return [l for l in r.stdout.splitlines() if about(l, mine)] if r.returncode else []

def refuse_cheaply(mine: list[str]) -> None:
    """Refuse the work before a commit is made, when what needs no build already fails on it. Nothing is written: no
    commit, no moved ref, no event on the board, and every file stays open in the card's scratch space."""
    found = judged_cheaply(mine)
    if not found:
        return
    print("\n".join(found))
    print("p8: nothing was committed, nothing is left staged, and your files are open where you left them. This was "
          "judged in the folder as it stands, before anything was written: no commit was made, no clean copy was "
          "built and no test was run. Fix these and commit again.")
    sys.exit(5)
