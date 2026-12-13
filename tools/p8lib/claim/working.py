"""Working on a card is a sign of its holder on every machine, and the holder of a card that was taken is told so on
its next command, with its scratch copies intact."""
from __future__ import annotations

import sys, time

from p8lib.gitio import Args, Json
from p8lib.record import Card, all_cards
from p8lib.sync import sync
from p8lib.heliograph import signal, signals
from p8lib.delivery.scratch import ledger, space
from p8lib.claim.holding import lease_term

WORK = ("open", "try", "drop", "put", "commit", "test")  # the commands that work on a card, and so renew its lease
ON_A_CARD = WORK + ("progress", "extend", "done")         # the commands an agent gives on a card it believes it holds

def card_of(a: Args, cards: dict[str, Card]) -> str | None:
    """The card a command works on: the one it names, or for p8 test the card that holds the module, the agent's own
    first, else one that was taken from it."""
    if getattr(a, "card", None):
        return str(a.card)
    module = getattr(a, "module", None)
    has = [cid for cid, c in sorted(cards.items()) if module in c.get("surface", [])]
    mine = [cid for cid in has if cards[cid].get("owner") == a.agent and cards[cid].get("status") == "doing"]
    found = mine or [cid for cid in has if taken_from(a.agent, cards[cid])]
    return found[0] if found else None

def taken_from(agent: str, c: Card) -> Json:
    """What a card says about being taken from this agent, its hand-back or its closing for it; nothing while the
    agent holds it again, or when it was never taken from it."""
    if c.get("owner") == agent and c.get("status") == "doing":
        return None
    for key in ("handed_back", "closed_by"):
        if (c.get(key) or {}).get("held_by") == agent:
            return c[key]
    return None

def holders_now(cid: str, c: Card, cards: dict[str, Card]) -> list[str]:
    """Who holds each module of this card now, on which other card."""
    return ["%s holds the module %s on card %s" % (k.get("owner"), m, kid) for m in c.get("surface", [])
            for kid, k in sorted(cards.items()) if kid != cid and k.get("status") == "doing" and m in k.get("surface", [])]

def how_to_go_on(agent: str, cid: str, c: Card, cards: dict[str, Card]) -> str:
    """The next step of an agent whose card was taken, as the board stands now."""
    if c.get("status") == "done":
        return "Its work is in, so the card stays done: cut a follow-up for what is left, and open your copies' files there."
    if c.get("status") == "doing":
        return "%s holds the card now. Tell them on the bus what your copies hold, or take other work." % c.get("owner")
    held = holders_now(cid, c, cards)
    if not held:
        return "It is open and its modules are free: claim it again, p8 claim %s --agent %s, and carry on where you were." % (cid, agent)
    return ("It is open, and %s. Claim it again once that lease runs out, p8 claim %s --agent %s, which says when; "
            "meanwhile ask for what you need: p8 need <path> --agent %s --why \"...\"" % ("; ".join(held), cid, agent, agent))

def told_it_was_taken(a: Args, cid: str, c: Card, cards: dict[str, Card]) -> None:
    """Stop a command of an agent whose card was taken from it, and say plainly what happened and to whom, that its
    scratch copies are intact, and how to carry on. Nothing of the copies is touched."""
    back = taken_from(a.agent, c)
    if not back:
        return
    how = "closed for you, its work being in," if c.get("status") == "done" else "handed back to the board"
    copies = sorted(ledger(cid))
    kept = ("Your scratch copies are intact: %d open file(s) in %s: %s." % (len(copies), space(cid), ", ".join(copies))
            if copies else "You had no file open on it, so there was no copy to lose.")
    print("p8: your card %s was %s for %s: %s." % (cid, how, back.get("by"), back.get("why")))
    print(kept)
    print(how_to_go_on(a.agent, cid, c, cards))
    sys.exit(3)

def due(agent: str, cid: str, now: float) -> bool:
    """Whether the agent's last flash on this card is older than a quarter of the lease, so a run of quick commands
    pushes the signal, and reads the board from origin, once in that time and never more."""
    last = signals().get(agent, {})
    return last.get("card") != cid or now - float(last.get("t") or 0) >= lease_term() * 15

def renew(a: Args, cid: str) -> None:
    """Flash that the agent works on the card, so its lease runs on every machine that reads the signal. The step
    it flashed last on this card is kept; with none, the flash says the command at step 0 of 0."""
    last = signals().get(str(a.agent), {})
    same = last.get("card") == cid and isinstance(last.get("step"), int) and isinstance(last.get("of"), int)
    step, of, note = (last["step"], last["of"], last.get("note") or "") if same else (0, 0, "at work: p8 %s" % a.cmd)
    signal(str(a.agent), card=cid, step=step, of=of, note=note)

def at_work(a: Args) -> None:
    """What every command on a card does first. An agent whose card was taken is told so and stopped, and an agent
    working on its card renews the card's lease, whichever machine it works on. The board is read from origin no
    more than once a quarter of the lease, together with that flash."""
    if a.cmd not in ON_A_CARD or not a.agent:
        return
    cards = all_cards()
    cid = card_of(a, cards)
    if cid is None or cid not in cards:
        return
    fresh = due(a.agent, cid, time.time())
    if fresh:
        sync()  # a card taken on another machine is known here only after the board is read from origin
        cards = all_cards()
    told_it_was_taken(a, cid, cards[cid], cards)
    mine = cards[cid].get("owner") == a.agent and cards[cid].get("status") == "doing"
    if fresh and mine and a.cmd in WORK:
        renew(a, cid)
