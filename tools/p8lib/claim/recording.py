"""What the record holds of a card's work on the trunk. A commit is recorded on the board before it moves the trunk, so
a trunk commit the record never heard of was made outside p8 commit, or by a commit stopped before that order held.
A card closes only on work the record holds a verification of.

An event is matched to a trunk commit by the hash it names. p8 follow, and a host that lands a pull request by rebase,
make a commit again under a new hash with the same change, so an event whose hash the trunk no longer holds is matched
to the trunk commit that makes the same change, by Git's patch id. Nothing is matched by the second a commit was made
in, since a commit made by hand can share that second with one the record names."""
from __future__ import annotations

import sys
from dataclasses import dataclass

from p8lib.gitio import git
from p8lib.record import Card, Event, events

@dataclass(frozen=True)
class Landed:
    """One commit on the trunk that carries a card's Card line: its full hash, and the short one people are shown."""
    commit: str
    short: str

def landed() -> dict[str, list[Landed]]:
    """Every card's commits on the trunk, oldest first, from one read of the history of the project's folder."""
    out: dict[str, list[Landed]] = {}
    said = git("log", "--reverse", "--format=%H %h %(trailers:key=Card,valueonly,separator=%x2C)", "HEAD", "--", ".", check=False).stdout
    for line in said.splitlines():
        commit, short, card = (line.split(" ", 2) + ["", ""])[:3]
        if card.strip():
            out.setdefault(card.strip(), []).append(Landed(commit, short))
    return out

def named(said: list[Event], kind: str, cid: str) -> list[str]:
    """The commits the record names in events of one kind on one card, oldest first."""
    return [str(e["commit"]) for e in said if e["kind"] == kind and e.get("card") == cid and e.get("commit")]

def patch_ids(commits: list[str]) -> dict[str, str]:
    """The patch id of each of these commits that Git still holds, by its full hash: what its change does to the files,
    which a replay keeps under a new hash. Two starts of Git, whatever the number of commits."""
    diffs = git("log", "--no-walk", "--ignore-missing", "--stdin", "-p", "--format=commit %H", inp="\n".join(commits) + "\n", check=False).stdout
    pairs = [l.split() for l in git("patch-id", "--stable", inp=diffs, check=False).stdout.splitlines()]
    return {c: p for p, c in pairs}

class Trunk:
    """Where on the trunk each commit stands, counted from the first, and where each commit an event names stands now:
    at its own hash, or, once p8 follow replayed it, at the commit that makes its change again."""

    def __init__(self) -> None:
        self.order = git("log", "--reverse", "--format=%H", "HEAD", check=False).stdout.split()  # kept while HEAD stays
        self.at = {h: i for i, h in enumerate(self.order)}
        self.by_start: dict[str, list[str]] = {}
        for h in self.order:
            self.by_start.setdefault(h[:7], []).append(h)
        self.found: dict[str, int | None] = {}

    def direct(self, commit: str) -> int | None:
        """Where a commit stands by its own hash, short or full, or None when the trunk does not hold that hash."""
        h = next((h for h in self.by_start.get(commit[:7], []) if h.startswith(commit)), None)
        return None if h is None else self.at[h]

    def place(self, asked: list[str], since: int) -> None:
        """Find where each named commit stands. One the trunk does not hold by hash was replayed, so it stands at the
        oldest trunk commit from since on that makes the same change and that no other replayed commit took."""
        lost = []
        for c in dict.fromkeys(asked):
            self.found[c] = self.direct(c)
            if self.found[c] is None:
                lost.append(c)
        if lost and self.order[since:]:
            self.replayed(lost, self.order[since:])

    def replayed(self, lost: list[str], spare: list[str]) -> None:
        """Place each named commit the trunk does not hold by hash at the oldest of spare that makes the same change, by
        Git's patch id. A change made again on other context lines has another patch id, so it stays unplaced until verified."""
        ids = patch_ids(lost + spare)
        free: dict[str, list[str]] = {}
        for h in spare:
            if h in ids:
                free.setdefault(ids[h], []).append(h)
        taken: dict[str | None, int | None] = {None: None}  # by full hash, so a short and a longer name of one commit agree
        for c in lost:
            full = next((k for k in ids if k.startswith(c) and k not in self.at), None)
            if full not in taken:
                again = free.get(ids[full], [])
                taken[full] = self.at[again.pop(0)] if again else None
            self.found[c] = taken[full]

    def where(self, commit: str) -> int:
        """Where a named commit stands, or -1 when it is on the trunk under no hash and no change."""
        found = self.found.get(commit)
        return -1 if found is None else found

def judged(cids: list[str], found: dict[str, list[Landed]], said: list[Event]) -> Trunk:
    """The trunk, with every commit that the events of these cards name placed on it. Only the trunk from the oldest
    of these cards' commits that no hash answers is read for its changes, so cards answered by hash cost nothing more."""
    trunk = Trunk()
    asked = [c for cid in cids for c in named(said, "commit", cid) + named(said, "verified", cid)]
    trunk.place(asked, len(trunk.order))  # by hash alone, so nothing is read for its change
    open_ = [trunk.at[l.commit] for cid in cids for l in unheard(cid, found.get(cid, []), said, trunk)]
    if open_:
        trunk.place(asked, min(open_))
    return trunk

def unheard(cid: str, mine: list[Landed], said: list[Event], trunk: Trunk) -> list[Landed]:
    """The trunk commits of a card the record holds no event of. A commit event answers the commit it names, and a
    verification of the card answers that commit and every one before it, because the clean copy it ran on held them all."""
    answered = {trunk.where(c) for c in named(said, "commit", cid)}
    checked = max((trunk.where(c) for c in named(said, "verified", cid)), default=-1)
    return [l for l in mine if trunk.at.get(l.commit, -1) not in answered and trunk.at.get(l.commit, -1) > checked]

def unheard_lines(cards: dict[str, Card]) -> list[str]:
    """One fault line for each trunk commit of a card not done that the record holds no event of. A done card closed
    on a verification, so only one still open can hold such a commit."""
    found, said = landed(), events()
    cids = sorted(k for k, c in cards.items() if c.get("status") != "done" and k in found)
    if not cids:
        return []
    trunk = judged(cids, found, said)
    out: list[str] = []
    for cid in cids:
        c = cards[cid]
        then = ("Its holder verifies it so the record holds it: p8 verify --agent %s" % c.get("owner") if c.get("status") == "doing"
                else "Claim the card and verify it so the record holds it: p8 verify --agent <you>")
        out += ["fault line: the trunk commit %s carries Card: %s and the record holds no event of it, so it was made outside p8 "
                "commit or by one stopped before it was recorded. %s" % (l.short, cid, then) for l in unheard(cid, found[cid], said, trunk)]
    return out

def refuse_unverified(cid: str, agent: str) -> None:
    """Refuse to close a card whose last commit on the trunk has no verification of the card at it or at a commit after
    it, so a card never closes on work nobody verified."""
    mine = landed().get(cid, [])
    if not mine:
        return
    said = events()
    trunk = judged([cid], {cid: mine}, said)
    if max((trunk.where(c) for c in named(said, "verified", cid)), default=-1) < trunk.at.get(mine[-1].commit, -1):
        sys.exit("p8: the record holds no verification of %s, the last commit of the card %s on the trunk, so the card would close "
                 "on work nobody verified. Verify it: p8 verify --agent %s, then p8 done again. The card stays open." % (mine[-1].short, cid, agent))
