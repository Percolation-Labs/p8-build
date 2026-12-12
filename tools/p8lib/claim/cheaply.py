"""The cheapest point of a commit: what can fail without a build is asked before the commit is made. [PHIL-22]

A cap, a boundary, a file over its size and a function too long are read from the files as they stand. Asking
before the commit is written costs one run of the check and nothing else, where asking after costs a commit
object, a moved ref, a board event, a held lock and a take-back, for a judgement worth none of it.
"""
from __future__ import annotations

import sys

from p8lib.gitio import Args
from p8lib.delivery.cheap import findings_about
from p8lib.settings import setting

def verifying(a: Args) -> bool:
    """Whether this commit is verified at all: what the command said, or else the setting verify.on_commit."""
    return bool(setting("verify.on_commit") if a.verify is None else a.verify)

def refuse_cheaply(mine: list[str]) -> None:
    """Refuse the work before a commit is made, when what needs no build already fails on it. The judgement is
    p8lib.delivery.cheap's one mechanism, asked here over the files this commit would take. Nothing is written: no
    commit, no moved ref, no event on the board, and every file stays open in the card's scratch space."""
    found = findings_about(mine)
    if not found:
        return
    print("\n".join(found))
    print("p8: nothing was committed, nothing is left staged, and your files are open where you left them. This was "
          "judged in the folder as it stands, before anything was written: no commit was made, no clean copy was "
          "built and no test was run. Fix these and commit again.")
    sys.exit(5)
