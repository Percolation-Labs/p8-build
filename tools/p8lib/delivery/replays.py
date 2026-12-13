"""A replay is new content: what a follow makes by replaying local commits on the trunk is verified and recorded
before the trunk moves to it.

A replayed commit is a three-way merge of a commit's change onto a trunk it was never verified on, so its tree is
content nobody tested, and its hash is a commit no event names. The trunk moves only to content that was verified:
a tree some verification already passed on stands, and any other is verified here, as a delivery of the replayed
commits, before anything moves. Once the trunk holds the replays, each is recorded as a commit of its card.
"""
from __future__ import annotations

import sys

from p8lib.gitio import git, tree_of
from p8lib.record import event, events
from p8lib.settings import verify_mode
from p8lib.delivery.verifying import verified
from p8lib.delivery.overlap import met
from p8lib.jurisdiction import schematic_at

def said(commit: str, key: str) -> str | None:
    """A trailer of a commit's message, such as Card or Agent. None when the commit has none."""
    out = git("log", "-1", "--format=%(trailers:key=" + key + ",valueonly,separator=%x2C)", commit).stdout.strip()
    return out.split(",")[0].strip() or None

def heard(later: list[str]) -> list[str]:
    """The local commits the record names by a commit event. A commit made by hand is not one of them, and a replay
    never makes it one: the record names only what p8 commit made."""
    named = [e.get("commit", "") for e in events() if e["kind"] == "commit"]
    return [c for c in later if any(n and c.startswith(n) for n in named)]

def stands(trees: set[str], since: str, mine: str, trunk: str) -> str | None:
    """Why the local work's own verification stands for the replay, or None: it was verified as it was made, and
    nothing the trunk gained since the merge-base meets it."""
    if tree_of(mine) not in trees:
        return None
    where = met(since, mine, trunk, schematic_at(trunk) or {})
    return None if where else "verified as %s, and what landed meanwhile meets none of it" % mine[:8]

def standing(head: str, since: str, mine: str, trunk: str) -> str | None:
    """What verification already stands for the replayed head, or None when it must be verified here."""
    trees = {e.get("tree") for e in events() if e["kind"] == "verified"}
    return "the replayed content passed before" if tree_of(head) in trees else stands(trees, since, mine, trunk)

def vouched(later: list[str], made: list[str], since: str, mine: str, trunk: str) -> None:
    """Refuse to move the trunk to replayed content that fails verification, and record the verification of the
    replayed head for every card a replayed commit belongs to, so each closes on what the trunk holds. A tree that
    passed before stands without a run. since is the old merge-base: a merge can break what either side changed, so
    both sides' changes are owed, never the replayed commits' alone."""
    named = heard(later)  # a commit made by hand among them leaves every card to its holder's own p8 verify
    head, cards = made[-1], sorted({c for c in (said(o, "Card") for o in later) if c}) if len(named) == len(later) else []
    alone = standing(head, since, mine, trunk)
    if alone:
        summary, secs = alone, 0.0
    else:
        print("the follow replayed %d local commits on the trunk as new content; verifying it before the trunk moves" % len(made), flush=True)
        v = verified("p8", head, cards[-1] if cards else None, tier="delivery", since=since)
        if v.failure:
            print(v.detail)
            sys.exit(v.failure + ". The replayed commits are not what was verified, so nothing was moved. Fix the work "
                     "on the trunk as it is now and commit again.")
        summary, secs = v.summary, v.secs
    print("the replayed content is verified: %s" % summary)
    for card in cards:
        event("verified", agent="p8", card=card, commit=head[:8], tree=tree_of(head), secs=secs, summary=summary, mode=verify_mode())

def recorded(later: list[str], made: list[str]) -> None:
    """Record each replayed commit that the record named as a commit of its card, as p8 commit records one, now that
    the trunk holds it. One made by hand stays unnamed, so p8 status still asks its holder to verify it."""
    kept = set(heard(later))
    for old, new in zip(later, made):
        card = said(old, "Card")
        if card and old in kept:
            files = len(git("diff-tree", "-r", "--no-commit-id", "--name-only", new).stdout.split())
            event("commit", agent=said(old, "Agent") or "p8", card=card, commit=new[:7], files=files, waited=0.0)
