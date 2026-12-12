"""A card nobody works on now: parked on the roadmap, or waiting on other cards in its holder's name."""
from __future__ import annotations

import sys

from p8lib.gitio import Args
from p8lib.record import Card, all_cards, events, read_card, write_card
from p8lib.sync import sync

def wait(a: Args, sha: str | None, c: Card, on: list[str]) -> None:
    """Set a card waiting on other cards. It keeps its holder and gives up its modules until it is claimed again."""
    unknown = [w for w in on if w not in all_cards()]
    if unknown:
        sys.exit("p8: no such card %s. A card waits on cards that are on the board." % ", ".join(unknown))
    c["status"], c["waits_on"], c["waits_why"] = "waiting", on, a.why
    write_card(a.card, c, sha, "waiting", agent=a.agent, on=on, why=a.why)
    sync()
    print("%s waits on %s. The board shows it as waiting, not as late, and its modules are free. When they are done, take it up "
          "again: p8 claim %s --agent %s" % (a.card, ", ".join(on), a.card, c.get("owner") or "<agent>"))

def cmd_park(a: Args) -> None:
    """Take a card off the board. Work that nobody is doing now belongs on the roadmap, not on the board. With --on,
    the card stays on the board as waiting on the cards named: its holder says so with --agent, it keeps the card,
    and the board counts no minutes against it until it is claimed again."""
    sha, c = read_card(a.card)
    if c is None:
        sys.exit("p8: no such card " + a.card)
    on = [w for w in (a.on or "").split(",") if w]
    if c["status"] == "doing" and not (on and a.agent == c.get("owner")):
        sys.exit("p8: %s holds that card. It is in progress, so it stays on the board. If it waits on other cards, its holder "
                 "says so: p8 park %s --agent %s --on <card,card> --why \"...\"" % (c.get("owner"), a.card, c.get("owner")))
    if on:
        wait(a, sha, c, on)
        return
    c["status"], c["owner"] = "parked", None
    write_card(a.card, c, sha, "parked", why=a.why)
    sync()
    print("parked %s. p8 roadmap lists it with the reason it waits." % a.card)

def cmd_roadmap(a: Args) -> None:
    """The cards that wait, each with the reason it waits. The roadmap is read from the board, so no document holds it."""
    sync()
    why = {e["card"]: e.get("why") for e in events() if e["kind"] == "parked"}  # the latest reason wins
    parked = {cid: c for cid, c in all_cards().items() if c["status"] == "parked"}
    for cid, c in sorted(parked.items()):
        print("%-18s %s" % (cid, c["title"]))
        print("    waits: %s" % (why.get(cid) or "no reason was recorded"))
    print("%d cards on the roadmap" % len(parked))
