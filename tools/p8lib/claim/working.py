"""Working on a card is a sign of its holder on every machine, and the holder of a card that was taken is told so on
its next command, with its scratch copies intact."""
from __future__ import annotations

import sys, time
from contextlib import contextmanager, nullcontext
from typing import ContextManager, Iterator

from p8lib.gitio import Args, Json
from p8lib.record import Card, all_cards
from p8lib.sync import sync
from p8lib.heliograph import beating, signal, signals
from p8lib.delivery.scratch import ledger, space
from p8lib.claim.awake import look
from p8lib.claim.holding import lease_term

WORK = ("open", "try", "drop", "put", "commit", "test")  # the commands that work on a card, and so renew its lease
ON_A_CARD = WORK + ("progress", "extend", "done", "wait") # the commands an agent gives on a card it believes it holds
FLASHES = ("progress", "extend", "done", "hand-back")      # the commands that give their own sign, or end the holding
LONG = {"verify": "verifying a commit", "pr": "delivering a pull request", "follow": "following the trunk",
        "wait": "waiting for what it was refused"}
# the long commands that beat every heliograph.BEAT_SECS while they run; p8 commit beats inside, around its verify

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

def own_card(agent: str, cards: dict[str, Card]) -> str | None:
    """The card a command that names none is a sign on: the card the agent flashed last if it still holds it, else
    the first card it holds, else none."""
    held = [cid for cid, c in sorted(cards.items()) if c.get("owner") == agent and c.get("status") == "doing"]
    last = signals().get(agent, {}).get("card")
    return last if last in held else (held[0] if held else None)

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

@contextmanager
def at_work(a: Args) -> Iterator[None]:
    """What every command given by an agent does around its work. An agent whose card was taken is told so and
    stopped, and any command of an agent that holds a card renews that card's lease on every machine, as a beat; the
    board is read from origin no more than once a quarter of the lease, together with that flash. A long command
    beats again every heliograph.BEAT_SECS while it runs, so a holder at work never counts as quiet."""
    with beat_for(a):
        yield

def signed(a: Args, agent: str) -> tuple[str, Card] | None:
    """The card this command is a sign on and that card as the board holds it, read from origin first when the
    agent's last flash on it is due, or none. An agent whose card was taken is told so and stopped here."""
    cards = all_cards()
    on_card = a.cmd in ON_A_CARD
    cid = card_of(a, cards) if on_card else own_card(agent, cards)
    if cid is None or cid not in cards:
        return None
    if on_card and due(agent, cid, time.time()):
        sync()  # a card taken on another machine is known here only after the board is read from origin
        cards = all_cards()
    if on_card:
        told_it_was_taken(a, cid, cards[cid], cards)
    return cid, cards[cid]

def beat_for(a: Args) -> ContextManager[None]:
    """The sign this command gives before it runs, and the beat it keeps while it runs: none for a command of an
    agent that holds no card."""
    agent = str(getattr(a, "agent", None) or "")
    if agent:
        look()  # how the clocks stand now, so a sleep after this command is known for one
    found = signed(a, agent) if agent else None
    if found is None:
        return nullcontext()
    cid, card = found
    mine = card.get("owner") == agent and card.get("status") == "doing"
    if mine and a.cmd not in FLASHES and due(agent, cid, time.time()):
        renew(a, cid)
    return beating(agent, cid, LONG[a.cmd]) if mine and a.cmd in LONG else nullcontext()
