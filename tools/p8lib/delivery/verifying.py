"""Verifying: one commit checked and tested in a clean copy of exactly itself. p8b verify plans, makes the copy,
builds its core and has the copy's own tool judge it; this records the verdict on the board."""
from __future__ import annotations

import json, os, sys
from dataclasses import dataclass

from p8lib.gitio import ENTRY, SEAT, TOP, local, tree_of
from p8lib.check import BUILD_IT, core_says
from p8lib.record import event, held_now

@dataclass(frozen=True)
class Verdict:
    """What a clean copy of a commit said. failure is why the work is not verified, or None when it is."""
    failure: str | None
    detail: str
    secs: float
    summary: str

def tools() -> list[str]:
    """The words that tell p8b which tool judges: the running one, and where the tool lies in the repository when it
    is kept there, so a clean copy that holds it is judged by its own and never by the shared folder's."""
    running, seat = os.path.dirname(os.path.realpath(ENTRY)), os.path.dirname(os.path.realpath(SEAT))
    own = ["--own", os.path.relpath(seat, TOP)] if seat.startswith(TOP + os.sep) else []
    entry = local(os.path.relpath(os.path.realpath(SEAT), TOP).replace(os.sep, "/")) if own else None
    return ["--tools", running, "--python", sys.executable, *own, *(["--entry", entry] if entry else [])]

def verdict(words: list[str]) -> Verdict:
    """The verdict p8b verify printed last, or the tool stops: nothing can be verified without it."""
    r = core_says(["verify", *words, *tools()])
    if r is None or r.returncode > 1:
        sys.exit("p8: nothing was verified, because no p8b that runs here knows p8b verify. %s%s" % (BUILD_IT, "\n" + r.stderr.strip() if r else ""))
    said = json.loads((r.stdout.strip().splitlines() or ["{}"])[-1])
    return Verdict(said.get("failure"), said.get("detail", ""), float(said.get("secs", 0.0)), said.get("summary", ""))

def tested(tests: list[str]) -> Verdict:
    """These tests run on the last commit in a clean copy of it, as a commit is verified, with no plan."""
    return verdict(["HEAD", "--tests", ",".join(tests)])

def verified(agent: str, head: str, card: str | None = None, tier: str = "commit", since: str | None = None) -> Verdict:
    """The verdict on one commit: what a clean copy of exactly that commit said, judged by p8b verify. The judgements
    that need no build are made before this, by each command at its own cheapest point. [PHIL-22] A commit that passes
    is recorded as verified, with the card it is a commit of, or the one its agent holds when no card is named."""
    v = verdict([head, *(["--delivery"] if tier == "delivery" else []), *(["--since", since] if since else [])])
    if v.failure is None:
        event("verified", agent=agent, card=card or held_now(agent), tree=tree_of(head), commit=head[:8], secs=v.secs, summary=v.summary, mode="surface")
    return v

def standing(module: str) -> str | None:
    """What the tests of one module said when they last passed here, on exactly the content they would run on now."""
    r = core_says(["verify", "--standing", module, *tools()[4:]])
    return r.stdout.strip() if r is not None and r.returncode == 0 else None
