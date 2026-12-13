"""The time budget: a commit answers for the time it adds, and the trunk's own cost is a fault line for everyone.

The same tests cost more on one machine than on another, and more on one machine while others work on it: processor
seconds grow with the load too. So a small fixed job is measured on either side of a run. It starts the same programs
a suite starts and slows down by the same part, and a cost is stated as what it would have been on this machine at rest.
"""
from __future__ import annotations

import json, os, shutil, subprocess, sys, tempfile
from dataclasses import asdict, dataclass
from typing import Callable

from p8lib.gitio import P8DIR, identity
from p8lib.record import events
from p8lib.settings import setting

ROOM = 1.2       # a run may cost a fifth more than the one before it: that is the spread of one unchanged suite, load taken out

COST = os.path.join(P8DIR, "verify-cost.json")  # what the last commit that stood cost here. It is this machine's own and never on the board

@dataclass(frozen=True)
class Cost:
    """What a machine knows of its own speed. secs is what the last verified commit took, as measured. reference is
    what the fixed job took around it, None when it was not measured. rest is the least that job ever took here."""
    secs: float | None = None
    reference: float | None = None
    rest: float | None = None

    def at_rest(self) -> float | None:
        """What the run would have cost on this machine with nothing else going on. Where the fixed job was not
        measured, what it did cost."""
        if not (self.secs and self.reference and self.rest):
            return self.secs
        return round(self.secs * self.rest / self.reference, 2)

def children() -> float:
    """The processor seconds the programs this process started have used so far."""
    t = os.times()
    return t.children_user + t.children_system

def reference() -> float:
    """The processor seconds of the fixed job: a small repository made, written to and read, and Python started, since
    that is what the tests of a project here do. It is never changed, or what it is weighed against means nothing."""
    began, where = children(), tempfile.mkdtemp(prefix="p8-reference-")
    env = {k: v for k, v in identity("p8").items() if k not in ("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE")}
    try:
        subprocess.run(["git", "init", "-q"], cwd=where, env=env, capture_output=True)
        for i in range(4):
            with open(os.path.join(where, str(i)), "w") as f:
                f.write(str(i))
            for cmd in (["add", "-A"], ["commit", "-q", "-m", "r"], ["status", "--porcelain"], ["log", "-3"]):
                subprocess.run(["git", *cmd], cwd=where, env=env, capture_output=True)
            subprocess.run([sys.executable, "-B", "-c", "import json, argparse"], cwd=where, capture_output=True)
    finally:
        shutil.rmtree(where, ignore_errors=True)
    return children() - began

def cost_here() -> Cost:
    """What this machine last measured, and nothing when it has measured nothing. A file an older p8 wrote has the
    seconds alone."""
    if not os.path.exists(COST):
        return Cost()
    with open(COST) as f:
        kept = json.load(f)
    return Cost(kept.get("secs"), kept.get("reference"), kept.get("rest"))

def keep_cost(cost: Cost) -> None:
    """Remember what a commit that stood cost here, for the next one to be weighed against."""
    with open(COST, "w") as f:
        json.dump(asdict(cost), f)

def near(secs: float | None, budget: float) -> bool:
    """Whether a cost is close enough to the budget for the load to decide. Below half of it nothing is measured, so a
    small project pays nothing for this."""
    return bool(secs and budget and 2 * secs > budget)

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

def before_run(budget: float) -> float | None:
    """The fixed job, measured before a run the load may decide. None where it will not."""
    return reference() if near(cost_here().secs, budget) else None

def after_run(secs: float, budget: float, before: float | None) -> Cost:
    """The cost of the run that just ended, with the fixed job measured again so that both ends of it count."""
    known = cost_here()
    if before is None and not near(secs, budget):
        return Cost(secs, None, known.rest)
    ends = [reference()] + ([] if before is None else [before])
    return Cost(secs, sum(ends) / len(ends), min(ends + ([known.rest] if known.rest else [])))

def slow_trunk() -> list[str]:
    """One fault line when the newest verified commit cost more than the budget. It is nobody's commit that is at
    fault, so it belongs on the board, where it stays until a card makes the tests faster."""
    last = next((e for e in reversed(events()) if e["kind"] == "verified"), None)
    budget = setting("testing.local_budget_secs")
    if last is None or last.get("secs", 0) <= budget:
        return []
    return ["fault line: verifying the trunk takes %.0fs of processor time, past the %d of testing.local_budget_secs. Cut a card to make the tests faster."
            % (last["secs"], budget)]
