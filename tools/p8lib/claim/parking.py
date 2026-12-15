"""A card nobody works on now: parked on the roadmap, or waiting on other cards in its holder's name."""
from __future__ import annotations

import sys, time

from p8lib.gitio import Args, Json, now
from p8lib.record import Card, all_cards, events, read_card, write_card
from p8lib.sync import sync
from p8lib.delivery.scratch import ledger, space
from p8lib.claim.flags import limit
from p8lib.claim.holding import expired, lease_term, stepping
from p8lib.claim.signs import silent_minutes
from p8lib.heliograph import signals
from p8lib.jurisdiction import Hold

BACK = "handed_back"            # what a card carries about the hand-back that put it back on the board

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
        sys.exit("p8: %s holds that card. It is in progress, so it stays on the board. If it waits on other cards, its holder says "
                 "so: p8 park %s --agent %s --on <card,card> --why \"...\". If its holder has stopped, hand the card back: "
                 "p8 hand-back %s --agent <you> --why \"...\"" % (c.get("owner"), a.card, c.get("owner"), a.card))
    if on:
        wait(a, sha, c, on)
        return
    c["status"], c["owner"] = "parked", None
    write_card(a.card, c, sha, "parked", why=a.why)
    sync()
    print("parked %s. p8 roadmap lists it with the reason it waits." % a.card)

def left_open(card: str) -> list[str]:
    """What the former holder left in the card's scratch space. It stays there: nothing of it reached the shared folder,
    so the next holder is told it is there and opens its own copies as the shared files stand."""
    book = ledger(card)
    return ["%d files are still open in the scratch space of the agent before you, untouched in the shared folder: %s"
            % (len(book), space(card))] if book else []

def taken_over(by: str, h: Hold, now: float) -> bool:
    """Hand back a card whose holder has been quiet past flow.quiet_minutes, because the next agent wants one of its
    modules. A lease is taken when somebody needs it, never on a timer: an agent that is still working keeps its card
    however long it has had it, and one that has stopped does not hold a module for good."""
    if not expired(h, now):
        return False
    sha, c = read_card(h.card)
    if c is None or c.get("status") != "doing":
        return False
    quiet = silent_minutes(h.holder, h.card, now)
    why = ("its lease ran out: %s was silent on it for %d minutes, past the %d of flow.quiet_minutes, as far as this machine can "
           "see, and %s wanted the module %s" % (h.holder, quiet or 0, lease_term(), by, h.module))
    back = {"held_by": h.holder, "by": by, "why": why, "silent_minutes": quiet, "step": None, "of": None, "note": None}
    c[BACK], c["status"], c["owner"] = back, "open", None
    if not write_card(h.card, c, sha, BACK, agent=by, **back):
        return False
    print("took over an expired lease: %s" % why)
    say_what_stays_open(h.card)
    return True

def say_what_stays_open(card: str) -> None:
    """What a card handed back still has open, for whoever takes it next, and the files whose leases it keeps. The
    copies stay: a hand-back may come mid-edit. Its leases stay on the card, so what it put keeps an owner."""
    still = sorted(ledger(card))
    if still:
        print("%d file(s) stay open in its scratch space for whoever takes it next: %s." % (len(still), ", ".join(still)))
    kept = sorted((read_card(card)[1] or {}).get("files") or [])
    if kept:
        print("the card keeps its file leases on %s, so nothing it put is left with no owner. Whoever claims it next commits them; "
              "another card that opens one carries what was put in it." % ", ".join(kept))

def left_at(holder: str, card: str) -> tuple[float | None, Json]:
    """How many minutes ago a holder was last heard from on its card, and its latest flash there."""
    quiet, flash = silent_minutes(holder, card, now()), signals().get(holder, {})
    return None if quiet is None else round(quiet, 1), flash if flash.get("card") == card else {}

def refuse_while_heard(a: Args, holder: str, quiet: float | None) -> None:
    """Refuse a hand-back by anyone but the holder while the holder is still heard from: inside a step it declared
    and has not finished, within flow.step_cap_minutes, or with a sign inside flow.card_minutes."""
    if stepping(Hold("", a.card, holder, 0.0), time.time()):
        sys.exit("p8: %s holds %s and declared a step on it that has not passed. A declared step holds the card to its end, "
                 "within flow.step_cap_minutes: p8 claim of one of its modules says when it runs out." % (holder, a.card))
    if quiet is not None and quiet <= limit():
        sys.exit("p8: %s holds %s and gave a sign %s minutes ago, inside the %d of flow.card_minutes. A card is handed back by its "
                 "holder, or by anyone once its holder has gone silent past that: p8 status measures it." % (
                     holder, a.card, quiet, limit()))

def cmd_hand_back(a: Args) -> None:
    """Hand a card back to the board, by its holder at any time or by anyone once that holder has given no sign past
    flow.card_minutes. The card returns to open and its modules are free, so one stopped agent cannot hold a module for
    good. An agent that said what blocks it and then fell silent is silent too. The next agent to claim it is told who handed it back, why, and the step its holder last flashed."""
    sha, c = read_card(a.card)
    if c is None:
        sys.exit("p8: no such card " + a.card)
    holder = c.get("owner")
    if c.get("status") != "doing" or not holder:
        sys.exit("p8: nobody holds %s, so there is nothing to hand back. It is %s." % (a.card, c.get("status")))
    quiet, flash = left_at(holder, a.card)
    if a.agent != holder:
        refuse_while_heard(a, holder, quiet)
    back = {"held_by": holder, "by": a.agent, "why": a.why, "silent_minutes": quiet, **{k: flash.get(k) for k in ("step", "of", "note")}}
    c[BACK], c["status"], c["owner"] = back, "open", None
    for gone in ("resumed", "waits_on", "waits_why"):
        c.pop(gone, None)
    if not write_card(a.card, c, sha, BACK, agent=a.agent, **back):
        sys.exit("p8: the card changed while it was handed back, try again")
    say_what_stays_open(a.card)
    sync()
    print("%s is back on the board: open, with no holder, and the modules %s free. %s held it and left it at %s. A hand-back is no "
          "fault by itself; the card now waits for an agent. Put the next one on it: p8 claim %s --agent <agent>" % (
              a.card, ", ".join(c.get("surface", [])) or "it names", holder, step_of(back), a.card))
    for line in left_open(a.card):
        print(line)

def step_of(back: Json) -> str:
    """The step the former holder last flashed, in the words the next agent is told it in."""
    if back.get("step") is None:
        return "no flashed step"
    return "step %s of %s: %s" % (back["step"], back["of"], back.get("note") or "no note")

def handed_back_line(c: Card) -> list[str]:
    """What the agent claiming a handed-back card is told: who handed it back and why, who held it before, what that
    holder last flashed and how long it had been silent, so nobody measures the same thing twice."""
    back: Json = c.get(BACK)
    if not back:
        return []
    silent = ", silent for %d minutes" % back["silent_minutes"] if back.get("silent_minutes") is not None else ""
    return ["Handed back by %s: %s. %s held it and left it at %s%s." % (
        back["by"], back["why"], back["held_by"], step_of(back), silent)]

def cmd_roadmap(a: Args) -> None:
    """The cards that wait, each with the reason it waits. The roadmap is read from the board, so no document holds it."""
    sync()
    why = {e["card"]: e.get("why") for e in events() if e["kind"] == "parked"}  # the latest reason wins
    parked = {cid: c for cid, c in all_cards().items() if c["status"] == "parked"}
    for cid, c in sorted(parked.items()):
        print("%-18s %s" % (cid, c["title"]))
        print("    waits: %s" % (why.get(cid) or "no reason was recorded"))
    print("%d cards on the roadmap" % len(parked))
