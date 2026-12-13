"""One holder for each file and each contract: what a claim, an extension, a commit and a closing card owe to that rule."""
from __future__ import annotations

import json, sys, time

from p8lib.gitio import Args, Json, blob_at, git
from p8lib.record import Card, all_cards, card_path, record
from p8lib.settings import raw_config
from p8lib.jurisdiction import Hold, leased, lost_to, module_of_path, overlaps
from p8lib.claim.signs import declared_step, silent_minutes
from p8lib.claim.recording import landed

def contracts_held_elsewhere(cid: str, contracts: list[str], cards: dict[str, Card]) -> list[Hold]:
    """The modules among these whose contract a card in play other than this one was cut with, each with who holds
    it. Sharing a module is no wait: files are leased one by one, and only a contract has one holder."""
    return [Hold(m, k, c.get("owner"), 0.0) for m in contracts for k, c in sorted(cards.items())
            if k != cid and c.get("status") == "doing" and m in (c.get("contract") or [])]

def lease_term() -> int:
    """The minutes an agent may be quiet before it counts as stopped and the leases its card holds free:
    flow.quiet_minutes."""
    found: object = raw_config().get("flow", {}).get("quiet_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10

def step_cap() -> int:
    """The longest a declared step holds a lease, in minutes from when it was declared: flow.step_cap_minutes,
    100 when the project does not set it, so a declared step outlasts many quiet periods."""
    found: object = raw_config().get("flow", {}).get("step_cap_minutes")
    return found if isinstance(found, int) and found > 0 else 100

def stepping(h: Hold, now: float) -> bool:
    """Whether the holder is inside a step it declared on that card, which holds the lease up to step_cap."""
    step = declared_step(h.holder, h.card)
    return step is not None and now < step[0] + 60 * min(step[1], step_cap())

def expired(h: Hold, now: float) -> bool:
    """Whether a lease may be taken: its holder has been silent on that card past flow.quiet_minutes, and the last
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
    """Write a card that now works in these modules. It loses if the card is no longer what was read. A module is
    where a card may work and holds nobody out: only files and contracts are held, and only the core decides them."""
    new = git("hash-object", "-w", "--stdin", inp=json.dumps(card, sort_keys=True, indent=1) + "\n").stdout.strip()
    path = card_path(a.card)
    return record(kind, _files={path: new}, card=a.card, agent=a.agent, **fields,
                  _guard=lambda t: blob_at(t, path) == sha)

def fault_lines(cards: dict[str, Card], only: str | None = None) -> list[str]:
    """One line for each file more than one card leases, or only those that touch one card. The lease decides once,
    so only a board written apart on two devices can hold such an overlap."""
    out: list[str] = []
    for p, hs in sorted(overlaps(cards).items()):
        if only is None or any(h.card == only for h in hs):
            rest = ", ".join("%s on card %s" % (h.holder, h.card) for h in hs[1:])
            out.append("fault line: the file %s has %d holders. %s leased it first on card %s and commits it. %s cannot commit it "
                       "and asks with p8 need." % (p, len(hs), hs[0].holder, hs[0].card, rest))
    return out

def solely_held(a: Args, paths: list[str]) -> list[str]:
    """The files of a card's box that its commit may take: those no other card leases. Two cards work in one module
    on files apart, so a file another card leases is its work, and this commit leaves it where it is. A file this card
    leases that another card leased first is named and stops the commit, unless the agent said to leave such files."""
    cards = all_cards()
    lost = lost_to(a.card, cards)
    others = {p for k, c in cards.items() if k != a.card for p in leased(c)}
    theirs = [p for p in paths if p in lost]
    for p in theirs:
        h = lost[p]
        print("%s: leased first by %s on card %s, not committed" % (p, h.holder, h.card))
        print('    ask for it: p8 need %s --agent %s --why "..."' % (p, a.agent))
    if theirs and not a.leave_unowned:
        print("p8: nothing was committed. A file has one holder at a time. Commit with --leave-unowned if your work does not need these files.")
        sys.exit(4)
    return [p for p in paths if p not in theirs and p not in others]

def owes_commit(cid: str, card: Card) -> bool:
    """Whether a card may not close yet: no commit carries its Card line, and the design did not mark it no_commit."""
    return not card.get("no_commit") and cid not in landed()
