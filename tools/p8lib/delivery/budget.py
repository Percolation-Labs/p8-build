"""The time budget: a commit answers for the time it adds, and the trunk's own cost is a fault line for everyone.

The same tests cost more on one machine than on another and a little more or less on every run. A commit that is
refused for time the trunk already took is refused by chance, and the agent who meets it has nothing to fix.
"""
from __future__ import annotations

import json, os
from typing import Callable

from p8lib.gitio import P8DIR
from p8lib.record import events
from p8lib.settings import setting

ROOM = 1.2       # a run may cost a fifth more than the one before it: that is the spread of one unchanged suite on a busy machine

COST = os.path.join(P8DIR, "verify-cost.json")  # what the last commit that stood cost here. It is this machine's own and never on the board

def cost_here() -> float | None:
    """The processor seconds the last verified commit took on this machine, or None when none is known."""
    if not os.path.exists(COST):
        return None
    with open(COST) as f:
        return float(json.load(f)["secs"])

def keep_cost(secs: float) -> None:
    """Remember what a commit that stood cost here, for the next one to be weighed against."""
    with open(COST, "w") as f:
        json.dump({"secs": secs}, f)

def weighed(secs: float, budget: float, before: Callable[[], float | None]) -> tuple[str | None, str | None]:
    """Why a run is refused for its time, and what to say about it when it stands. Inside the budget there is nothing
    to ask. Over it, what the trunk cost before the commit decides, and it is asked for only then."""
    if secs <= budget:
        return None, None
    was = before()
    if was is None:
        return "p8: verification took %.0fs of processor time and the budget is %ds. Make it faster or do less before you deliver." % (secs, budget), None
    if secs > was * ROOM:
        return ("p8: verification took %.0fs of processor time. Before this commit it took %.0fs, and the budget is %ds. "
                "Make what this commit adds faster, or do less, before you deliver." % (secs, was, budget)), None
    return None, ("p8: verification took %.0fs of processor time, over the budget of %ds, and the trunk took %.0fs before this commit. "
                  "The commit is not refused for what the trunk already costs." % (secs, budget, was))

def slow_trunk() -> list[str]:
    """One fault line when the newest verified commit cost more than the budget. It is nobody's commit that is at
    fault, so it belongs on the board, where it stays until a card makes the tests faster."""
    last = next((e for e in reversed(events()) if e["kind"] == "verified"), None)
    budget = setting("testing.local_budget_secs")
    if last is None or last.get("secs", 0) <= budget:
        return []
    return ["fault line: verifying the trunk takes %.0fs of processor time, past the %d of testing.local_budget_secs. Cut a card to make the tests faster."
            % (last["secs"], budget)]
