"""The board as a whole: opened from the schematic, and printed for whoever asks what there is to do."""
from __future__ import annotations

from p8lib.gitio import Args, now as clock, schematic
from p8lib.record import Card, all_cards, read_card, write_card
from p8lib.record.needs import needs, tally
from p8lib.sync import sync
from p8lib.claim.flags import flags, notes
from p8lib.claim.founding import drawn
from p8lib.claim.waits import Waits, waits_now

def surface_of(drawn: Card, cur: Card) -> list[str]:
    """The modules a card works on: the ones the schematic gives it, then the ones it was extended into."""
    drawn_for: list[str] = drawn["surface"]
    return drawn_for + [m for m in cur.get("extended", []) if m not in drawn_for]

def reboxed(c: Card, cur: Card) -> Card | None:
    """A card on the board as the schematic draws it now: its module, its surface, whether it commits, and the contracts
    it was cut with. None when the board already says the same."""
    stale = cur["module"] != c["module"] or cur.get("no_commit") != c.get("no_commit") or cur.get("contract") != c.get("contract")
    if not stale and ("surface" not in c or (cur.get("surface") == surface_of(c, cur) and "box" not in cur)):
        return None
    new: Card = {k: v for k, v in cur.items() if k not in ("box", "no_commit", "contract")}  # the schematic is the source
    new["module"] = c["module"]  # a card that removed the module it was cut under is drawn under another
    if "surface" in c:
        new["surface"] = surface_of(c, cur)
    return {**new, **{k: c[k] for k in ("no_commit", "contract") if c.get(k)}}

def cmd_init_board(a: Args) -> None:
    """Open a card on the board for each card in the schematic, and give each card the module, the surface and the
    contracts the schematic gives it."""
    s = schematic()
    for c in s["cards"]:
        sha, cur = read_card(c["id"])
        if cur is None:
            write_card(c["id"], {**c, "status": "open", "owner": None}, None, "open")
        elif (drawn_now := reboxed(c, cur)) is not None:
            write_card(c["id"], drawn_now, sha, "rebox")
    sync()
    print("board ready: %d cards" % len(s["cards"]))

def folded(cards: dict[str, Card], attached: dict[str, tuple[int, int]]) -> list[str]:
    """The one line the finished cards become, with how many of them took a need no commit has answered, since no
    other line of the board would say so."""
    done = [cid for cid, c in cards.items() if c.get("status") == "done"]
    owing = sum(answered < asked for asked, answered in (attached[cid] for cid in done if cid in attached))
    owe = ", %d of them with a need not answered yet" % owing if owing else ""
    return ["finished cards: %d%s. List them: p8 board --all" % (len(done), owe)] if done else []

def cmd_board(a: Args) -> Waits:
    """The cards on the board with their holders, then a fault line for everything that waits on someone: a module
    with two holders, a card in hand past flow.card_minutes, an open card or a need nobody took in time and a
    done card whose commit never reached origin's trunk.
    Finished cards are one line with their count, and --all lists them too. Under a card: what closes it when it is
    in play, the card it is queued behind, or the cards it waits on."""
    sync()
    said = waits_now(["board"] + ["--all"] * bool(a.all))
    cards = {k: c for k, c in all_cards().items() if c.get("status") != "parked"}
    found = needs()
    attached = tally(found)
    s, now = schematic(), clock()
    for cid, c in sorted(cards.items()):
        if c.get("status") == "done" and not a.all:
            continue
        asked = " [needs %d, answered %d]" % attached[cid] if cid in attached else ""
        print("%-18s %-6s %-10s %s%s" % (cid, c.get("status"), c.get("owner") or "-", c.get("title"), asked))
        for note in notes(cid, c, cards, (drawn(cid, s) or c).get("accept")):
            print("    " + note)
    for line in ([] if a.all else folded(cards, attached)) + flags(cards, found, now, said.idle) + said.undelivered:
        print(line)
    return said
