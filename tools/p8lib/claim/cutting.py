"""Cutting a card: one step draws it in the schematic, commits that one change and opens it on the board."""
from __future__ import annotations

import json, sys

from p8lib.gitio import Args, Json, PREFIX, blob_at, commit_at, git, new_commit, schematic
from p8lib.record import Card, all_cards, write_card, writes_here
from p8lib.sync import sync
from p8lib.delivery.drawing import PATH, with_card
from p8lib.delivery.landing import landing, trunk_still
from p8lib.delivery.written import put_change
from p8lib.claim.capping import refuse_at_cap
from p8lib.claim.founding import founding
from p8lib.claim.holding import contracts_held_elsewhere

def finished(s: Json) -> list[Card]:
    """The cards a schematic draws that are done on the board. Git keeps the commit that drew each and the board keeps
    the card, so the drawing need not. The founding cards stay: their place in it says whether the founding is over."""
    board = all_cards()
    return [c for c in s["cards"] if board.get(c["id"], {}).get("status") == "done" and c["id"] not in founding(s)]

def draw(card: Card, after: str | None, agent: str) -> str:
    """Draw a card in the schematic, take out the cards that are done, and commit that one change, whatever else lies
    uncommitted in the shared folder. The commit is made from the schematic of the last commit, so it carries the
    cut and nothing more, and its message names the cards it takes out. The shared
    file gets the same card through the landing every put uses, whole or not at all, and keeps what others changed
    in it, and so does the copy of any card that has the schematic open. It waits for a commit that is being verified, so it never lands on one that may be taken back."""
    with trunk_still(agent, "cut"):
        head = commit_at("HEAD")
        was = blob_at(head, PREFIX + PATH)
        if was is None:
            sys.exit("p8: the last commit has no %s, so there is nothing to draw a card in. Commit the design first." % PATH)
        text = git("cat-file", "-p", was).stdout
        if card["id"] in [c["id"] for c in json.loads(text)["cards"]]:  # the folder's drawing is behind the trunk's [#188]
            sys.exit("p8: the card %s is drawn in the last commit already, and the shared folder's %s is behind it. Nothing was cut." % (card["id"], PATH))
        gone = finished(json.loads(text))
        new = git("hash-object", "-w", "--stdin", inp=with_card(text, card, after, gone)).stdout.strip()
        done = "Done, and out of the drawing: %s.\n\n" % ", ".join(c["id"] for c in gone) if gone else ""
        commit = new_commit(head, {PREFIX + PATH: new}, "card: %s\n\n%sCut: %s\nAgent: %s" % (card["title"], done, card["id"], agent), who=agent)
        with landing():
            git("update-ref", "-m", "p8 cut", "HEAD", commit, head)
            if git("ls-files", "-s", "--", PATH).stdout.split()[1:2] == [was]:  # nothing of the schematic was staged
                git("update-index", "--cacheinfo", "100644,%s,%s" % (new, PREFIX + PATH))
            put_change(PATH, lambda text: with_card(text, card, after, gone))
    return commit[:7]

def refuse_unlandable() -> None:
    """Stop a cut whose drawing could not reach the shared folder, before it moves the trunk: no p8b here lands files."""
    from p8lib.check import BUILD_IT, core_says  # asked here: p8lib.check reads the folder the drawing lands in
    if core_says(["land", "--held"], given="") is None:
        sys.exit("p8: no p8b that runs here and lands files came with the tool, so the drawing could not reach the shared folder. "
                 "Nothing was cut. " + BUILD_IT)

def refuse_undrawn(a: Args, surface: list[str]) -> None:
    """Stop a cut that names a module the schematic does not draw, a card that exists, or a card to follow that does not."""
    s = schematic()
    drawn = [m["id"] for m in s["modules"]]
    missing = [m for m in dict.fromkeys([a.module] + surface) if m not in drawn]
    if missing:
        sys.exit("p8: no module %s in the schematic. Nothing was cut. A card names modules that are drawn: %s." % (", ".join(missing), ", ".join(drawn)))
    ids = [c["id"] for c in s["cards"]]
    board = all_cards()
    if a.card in ids or a.card in board:
        sys.exit("p8: the card %s exists. Nothing was cut." % a.card)
    if a.after and a.after not in ids and board.get(a.after, {}).get("status") != "done":  # a done card has no place left
        sys.exit("p8: no card %s in the schematic to cut %s after. Nothing was cut." % (a.after, a.card))

def cmd_cut(a: Args) -> None:
    """Cut a card in one step: draw it in the schematic, commit that one change with the subject card: <title>, and
    open it on the board. The cards that are done leave the drawing in the same commit, all but the founding cards. Nothing is edited by hand and nothing is left uncommitted, so no other commit meets it. It
    refuses a module that is not drawn, and any card while the board is at 20 open cards or at flow.max_open_needs: it then names the
    batch to answer first, and p8 needs --take, which no cap stops, still puts needs on a card. A card that was cut with a contract a card in play holds is cut all the same and is queued behind it; one that only
    shares a module with a card in play is not."""
    writes_here()  # the drawing is committed before the card goes on the board
    surface = [m for m in a.surface.split(",") if m]
    refuse_undrawn(a, surface)
    refuse_at_cap(a.agent)
    refuse_unlandable()
    card: Card = {"id": a.card, "module": a.module, "title": a.title, "surface": surface, **({"accept": a.accept} if a.accept else {})}
    commit = draw(card, a.after, a.agent)
    if not write_card(a.card, {**card, "status": "open", "owner": None}, None, "open", agent=a.agent):
        sys.exit("p8: the card %s is drawn in commit %s, but the board took a card of that name meanwhile. Run p8 init." % (a.card, commit))
    sync()
    print("cut %s in commit %s: it is drawn in %s and open on the board. Put an agent on it: p8 claim %s --agent <agent>" % (a.card, commit, PATH, a.card))
    for h in contracts_held_elsewhere(a.card, card.get("contract") or [], all_cards()):
        print("queued behind %s: the contract of the module %s is held by %s on that card, and a contract has one holder at a time." % (h.card, h.module, h.holder))
