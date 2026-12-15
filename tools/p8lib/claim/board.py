"""The board as a whole: opened from the schematic, and printed for whoever asks what there is to do."""
from __future__ import annotations

import sys

from p8lib.gitio import Args, ENTRY, RUNNING, schematic
from p8lib.gitio.home import beside
from p8lib.check import core_says, installed_answers
from p8lib.record import Card, all_cards, events
from p8lib.claim.flags import notes
from p8lib.claim.founding import drawn
from p8lib.claim.waits import Need, tally

def cmd_init_board(a: Args) -> None:
    """p8 init with nothing after it, inside a project, as p8b init answers it: a card on the board for each card of
    the schematic, each with the module, the surface and the contracts the schematic gives it, and the hook that
    refuses a push to main while pull requests are required."""
    r = core_says(["init", "--tool", beside(RUNNING), "--entry", ENTRY], stream=True)
    if r is None:
        installed_answers(sys.argv[1:])
    sys.stdout.write(r.stdout or "")
    sys.stderr.write(r.stderr or "")
    sys.exit(r.returncode)

def folded(cards: dict[str, Card], attached: dict[str, tuple[int, int]]) -> list[str]:
    """The one line the finished cards become, with how many of them took a need no commit has answered, since no
    other line of the board would say so."""
    done = [cid for cid, c in cards.items() if c.get("status") == "done"]
    owing = sum(answered < asked for asked, answered in (attached[cid] for cid in done if cid in attached))
    owe = ", %d of them with a need not answered yet" % owing if owing else ""
    return ["finished cards: %d%s. List them: p8 status --cards --all" % (len(done), owe)] if done else []

def card_lines(needs: list[Need], every: bool) -> list[str]:
    """The cards on the board with their holders, the finished ones one line with their count unless every is asked.
    Under a card: what closes it when it is in play, the card it is queued behind, or the cards it waits on."""
    cards = {k: c for k, c in all_cards().items() if c.get("status") != "parked"}
    attached, s, out = tally(needs), schematic(), []
    for cid, c in sorted(cards.items()):
        if c.get("status") == "done" and not every:
            continue
        asked = " [needs %d, answered %d]" % attached[cid] if cid in attached else ""
        out.append("%-18s %-6s %-10s %s%s" % (cid, c.get("status"), c.get("owner") or "-", c.get("title"), asked))
        out += ["    " + note for note in notes(cid, c, cards, (drawn(cid, s) or c).get("accept"))]
    return out + ([] if every else folded(cards, attached))

def parked_lines() -> list[str]:
    """The cards that wait, each with the reason it waits. The roadmap is read from the board, so no document holds it."""
    why = {e["card"]: e.get("why") for e in events() if e["kind"] == "parked"}  # the latest reason wins
    parked = {cid: c for cid, c in all_cards().items() if c["status"] == "parked"}
    out = [line for cid, c in sorted(parked.items()) for line in ("%-18s %s" % (cid, c["title"]), "    waits: %s" % (why.get(cid) or "no reason was recorded"))]
    return out + ["%d cards on the roadmap" % len(parked)]
