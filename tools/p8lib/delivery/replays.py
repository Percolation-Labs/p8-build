"""A replay is new content: what a follow makes by replaying local commits on the trunk is verified and recorded
before the trunk moves to it.

A replayed commit is a three-way merge of a commit's change onto a trunk it was never verified on, so its tree is
content nobody tested, and its hash is a commit no event names. The trunk moves only to content that was verified:
a tree some verification already passed on stands, and any other is verified here, as a delivery of the replayed
commits, before anything moves. Once the trunk holds the replays, each is recorded as a commit of its card.
"""
from __future__ import annotations

import re, sys
from dataclasses import dataclass

from p8lib.gitio import git, tree_of
from p8lib.record import event, events
from p8lib.settings import verify_mode
from p8lib.delivery.verifying import verified
from p8lib.delivery.overlap import met
from p8lib.delivery.resolving import failed_before, failing
from p8lib.jurisdiction import schematic_at

@dataclass(frozen=True)
class Replays:
    """What a follow makes of the waiting commits. later are the ones it replays and made what each became, in order.
    passed are the ones the trunk holds in another form, each with that form. settled says whether a disagreement was
    settled on the way, so the result is not what the local work was verified as."""
    later: list[str]
    made: list[str]
    passed: list[tuple[str, str]]
    settled: bool

@dataclass(frozen=True)
class Marks:
    """What names a commit however often it is made again: who wrote it, when and under which subject, its card, and
    the clauses it brought."""
    written: str
    card: str
    clauses: frozenset[str]

def marks(which: list[str]) -> dict[str, Marks]:
    """The marks of the commits that git log answers for these words, newest first."""
    out: dict[str, Marks] = {}
    for record in git("log", "--format=%H%x1f%ae %at %s%x1f%B%x1e", *which).stdout.split("\x1e")[:-1]:
        sha, written, body = record.strip().split("\x1f")
        cards = re.findall(r"^Card: (.+?)\s*$", body, re.M)
        out[sha] = Marks(written, cards[-1] if cards else "", frozenset(re.findall(r"^Clause: (.+?)\s*$", body, re.M)))
    return out

def changed_by(commit: str) -> set[str]:
    """The files one commit changes."""
    return set(git("diff-tree", "-r", "--root", "--name-only", "--no-commit-id", commit).stdout.splitlines())

def another_form(commit: str, since: str, trunk: str) -> str | None:
    """The trunk's own form of a commit that was replayed, resolved and delivered from elsewhere, or None. It is for the
    same card, and has the same author, time and subject or brings every clause this one brings. It changes every file
    this one changes: a commit that changes one more holds work the trunk may lack, so it is never passed over."""
    mine = marks(["--no-walk", commit])[commit]
    for sha, m in marks([since + ".." + trunk]).items():
        same = m.written == mine.written or (mine.clauses and mine.clauses <= m.clauses)
        if same and m.card == mine.card and changed_by(commit) <= changed_by(sha):
            return sha
    return None

def said(commit: str, key: str) -> str | None:
    """A trailer of a commit's message, such as Card or Agent. None when the commit has none."""
    out = git("log", "-1", "--format=%(trailers:key=" + key + ",valueonly,separator=%x2C)", commit).stdout.strip()
    return out.split(",")[0].strip() or None

def heard(later: list[str]) -> list[str]:
    """The local commits the record names by a commit event. A commit made by hand is not one of them, and a replay
    never makes it one: the record names only what p8 commit made."""
    named = [e.get("commit", "") for e in events() if e["kind"] == "commit"]
    return [c for c in later if any(n and c.startswith(n) for n in named)]

def stands(trees: dict[str, str], since: str, mine: str, trunk: str) -> str | None:
    """Why the local work's own verification stands for the replay, or None: it was verified as it was made, and
    nothing the trunk gained since the merge-base meets it. What that verification said is carried, so p8 done takes it."""
    if tree_of(mine) not in trees:
        return None
    where = met(since, mine, trunk, schematic_at(trunk) or {})
    return None if where else "verified as %s, and what landed meanwhile meets none of it: %s" % (mine[:8], trees[tree_of(mine)])

def standing(r: Replays, since: str, mine: str, trunk: str) -> str | None:
    """What verification already stands for the replayed head, or None when it must be verified here. The local work's
    own never stands for a replay in which a disagreement was settled: nobody verified what came of it."""
    trees = {str(e.get("tree")): str(e.get("summary", "")) for e in events() if e["kind"] == "verified"}
    if tree_of(r.made[-1]) in trees:
        return "the replayed content passed before"
    return None if r.settled else stands(trees, since, mine, trunk)

def vouched(r: Replays, since: str, mine: str, trunk: str, me: str | None) -> None:
    """Refuse to move the trunk to replayed content that fails verification, and record the verification of the
    replayed head for every card a replayed commit belongs to, so each closes on what the trunk holds. A tree that
    passed before stands without a run. since is the old merge-base: a merge can break what either side changed, so
    both sides' changes are owed, never the replayed commits' alone."""
    later, made = r.later, r.made
    named = heard(later)  # a commit made by hand among them leaves every card to its holder's own p8 verify
    head, cards = made[-1], sorted({c for c in (said(o, "Card") for o in later) if c}) if len(named) == len(later) else []
    alone = standing(r, since, mine, trunk)
    if alone:
        summary, secs = alone, 0.0
    else:
        failed_before(later, head, me)
        print("the follow replayed %d local commits on the trunk as new content; verifying it before the trunk moves" % len(made), flush=True)
        v = verified("p8", head, cards[-1] if cards else None, tier="delivery", since=since)
        if v.failure:
            print(v.detail)
            sys.exit(v.failure + ". The replayed commits are not what was verified, so nothing was moved. "
                     + failing(later, made, me))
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
