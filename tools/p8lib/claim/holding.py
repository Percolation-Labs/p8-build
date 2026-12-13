"""One holder for each module: what a claim, an extension, a commit and a closing card owe to that rule."""
from __future__ import annotations

import json, sys, time

from p8lib.gitio import Args, Json, blob_at, git
from p8lib.record import Card, all_cards, card_path, record
from p8lib.settings import raw_config
from p8lib.jurisdiction import Hold, lost_to, module_of_path, overlaps
from p8lib.claim.signs import declared_step, silent_minutes

def held_elsewhere(cid: str, modules: list[str], cards: dict[str, Card]) -> list[Hold]:
    """The modules among these that a card in play other than this one already has, each with who holds it."""
    return [Hold(m, k, c.get("owner"), 0.0) for m in modules for k, c in sorted(cards.items())
            if k != cid and c.get("status") == "doing" and m in c.get("surface", [])]

def lease_term() -> int:
    """The minutes an agent may be silent before the lease its card holds may be taken: flow.lease_minutes."""
    found: object = raw_config().get("flow", {}).get("lease_minutes", 25)
    return found if isinstance(found, int) and found > 0 else 25

def step_cap() -> int:
    """The longest a declared step holds a lease, in minutes from when it was declared: flow.step_cap_minutes, four
    times flow.lease_minutes when the project does not set it."""
    found: object = raw_config().get("flow", {}).get("step_cap_minutes")
    return found if isinstance(found, int) and found > 0 else 4 * lease_term()

def stepping(h: Hold, now: float) -> bool:
    """Whether the holder is inside a step it declared on that card, which holds the lease up to step_cap."""
    step = declared_step(h.holder, h.card)
    return step is not None and now < step[0] + 60 * min(step[1], step_cap())

def expired(h: Hold, now: float) -> bool:
    """Whether a lease may be taken: its holder has been silent on that card past flow.lease_minutes, and the last
    step it declared there has passed. A card being worked on, by any command on it or a flash, is never expired
    however long it has been in hand."""
    quiet = silent_minutes(h.holder, h.card, now)
    return quiet is not None and quiet > lease_term() and not stepping(h, now)

def refuse_done(a: Args, c: Card) -> None:
    """Refuse the claim of a card that is done, whoever closed it, and say how to go on. What others waited on and was
    reported as finished stays finished, so more work on it is a card of its own."""
    if c.get("status") == "done":
        sys.exit('p8: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that: '
                 'p8 cut <new-card> --module %s --title "..." --surface %s --agent %s' % (
                     a.card, c.get("owner"), c.get("module"), ",".join(c.get("surface", [])), a.agent))

def refuse_held(a: Args, found: list[Hold]) -> None:
    """Say who holds each module that was asked for and end with status 3, as a claim does on an occupied card."""
    for h in found:
        quiet = silent_minutes(h.holder, h.card, time.time())
        print("occupied: the module %s is held by %s on card %s, last heard from %s. A module has one holder at a time."
              % (h.module, h.holder, h.card, "%d minutes ago" % quiet if quiet is not None else "not yet on that card"))
    print('p8: nothing was taken. Ask for what you need in it: p8 need <path> --agent %s --why "..."' % a.agent)
    sys.exit(3)

def take(a: Args, card: Card, sha: str | None, kind: str, modules: list[str], **fields: Json) -> bool:
    """Write a card that now holds these modules. It loses if the card is no longer what was read, or if another
    card in play came to hold one of the modules meanwhile, so two claims at once cannot both win a module."""
    new = git("hash-object", "-w", "--stdin", inp=json.dumps(card, sort_keys=True, indent=1) + "\n").stdout.strip()
    path = card_path(a.card)
    return record(kind, _files={path: new}, card=a.card, agent=a.agent, **fields,
                  _guard=lambda t: blob_at(t, path) == sha and not held_elsewhere(a.card, modules, all_cards()))

def fault_lines(cards: dict[str, Card], only: str | None = None) -> list[str]:
    """One line for each module with more than one holder, or only those that touch one card. The board can hold
    such an overlap from before the rule, or from two devices that claimed apart."""
    out: list[str] = []
    for m, hs in sorted(overlaps(cards).items()):
        if only is None or any(h.card == only for h in hs):
            rest = ", ".join("%s on card %s" % (h.holder, h.card) for h in hs[1:])
            out.append("fault line: the module %s has %d holders. %s took it first on card %s and commits it. %s cannot commit it "
                       "and asks with p8 need." % (m, len(hs), hs[0].holder, hs[0].card, rest))
    return out

def solely_held(a: Args, paths: list[str]) -> list[str]:
    """The files of a card's box that its commit may take: those in modules the card alone holds. A file in a
    module another card took first is named and stops the commit, unless the agent said to leave such files."""
    lost = lost_to(a.card, all_cards())
    theirs = [p for p in paths if module_of_path(p) in lost]
    for p in theirs:
        h = lost[module_of_path(p) or ""]
        print("%s: the module %s was taken first by %s on card %s, not committed" % (p, h.module, h.holder, h.card))
        print('    ask for it: p8 need %s --agent %s --why "..."' % (p, a.agent))
    if theirs and not a.leave_unowned:
        print("p8: nothing was committed. A module has one holder at a time. Commit with --leave-unowned if your work does not need these files.")
        sys.exit(4)
    return [p for p in paths if p not in theirs]

def owes_commit(cid: str, card: Card) -> bool:
    """Whether a card may not close yet: no commit carries its Card line, and the design did not mark it no_commit."""
    if card.get("no_commit"):
        return False
    said = git("log", "--format=%(trailers:key=Card,valueonly)", "--", ".").stdout
    return cid not in {line.strip() for line in said.splitlines()}
