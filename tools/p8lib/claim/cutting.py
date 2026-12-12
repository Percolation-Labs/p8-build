"""Cutting a card: one step draws it in the schematic, commits that one change and opens it on the board."""
from __future__ import annotations

import fcntl, os, sys

from p8lib.gitio import Args, P8DIR, PREFIX, blob_at, commit_at, git, new_commit, schematic
from p8lib.record import Card, all_cards, write_card
from p8lib.sync import sync
from p8lib.delivery.drawing import PATH, with_card
from p8lib.delivery.landing import landing
from p8lib.delivery.written import put_change
from p8lib.claim.holding import held_elsewhere

def draw(card: Card, after: str | None, agent: str) -> str:
    """Draw a card in the schematic and commit that one change, whatever else lies uncommitted in the shared folder.
    The commit is made from the schematic of the last commit, so it carries the card and nothing more. The shared
    file gets the same card through the landing every put uses, whole or not at all, and keeps what others changed
    in it, and so does the copy of any card that has the schematic open. It waits for a commit that is being verified, so it never lands on one that may be taken back."""
    with open(os.path.join(P8DIR, "commit.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        head = commit_at("HEAD")
        was = blob_at(head, PREFIX + PATH)
        if was is None:
            sys.exit("p8: the last commit has no %s, so there is nothing to draw a card in. Commit the design first." % PATH)
        new = git("hash-object", "-w", "--stdin", inp=with_card(git("cat-file", "-p", was).stdout, card, after)).stdout.strip()
        commit = new_commit(head, {PREFIX + PATH: new}, "card: %s\n\nCut: %s\nAgent: %s" % (card["title"], card["id"], agent), who=agent)
        with landing():
            git("update-ref", "-m", "p8 cut", "HEAD", commit, head)
            if git("ls-files", "-s", "--", PATH).stdout.split()[1:2] == [was]:  # nothing of the schematic was staged
                git("update-index", "--cacheinfo", "100644,%s,%s" % (new, PREFIX + PATH))
            put_change(PATH, lambda text: with_card(text, card, after))
    return commit[:7]

def refuse_undrawn(a: Args, surface: list[str]) -> None:
    """Stop a cut that names a module the schematic does not draw, a card that exists, or a card to follow that does not."""
    s = schematic()
    drawn = [m["id"] for m in s["modules"]]
    missing = [m for m in dict.fromkeys([a.module] + surface) if m not in drawn]
    if missing:
        sys.exit("p8: no module %s in the schematic. Nothing was cut. A card names modules that are drawn: %s." % (", ".join(missing), ", ".join(drawn)))
    ids = [c["id"] for c in s["cards"]]
    if a.card in ids or a.card in all_cards():
        sys.exit("p8: the card %s exists. Nothing was cut." % a.card)
    if a.after and a.after not in ids:
        sys.exit("p8: no card %s in the schematic to cut %s after. Nothing was cut." % (a.after, a.card))

def cmd_cut(a: Args) -> None:
    """Cut a card in one step: draw it in the schematic, commit that one change with the subject card: <title>, and
    open it on the board. Nothing is edited by hand and nothing is left uncommitted, so no other commit meets it. It
    refuses a module that is not drawn. A card whose module a card in play holds is cut all the same and is queued behind it."""
    surface = [m for m in a.surface.split(",") if m]
    refuse_undrawn(a, surface)
    card: Card = {"id": a.card, "module": a.module, "title": a.title, "surface": surface, **({"accept": a.accept} if a.accept else {})}
    commit = draw(card, a.after, a.agent)
    if not write_card(a.card, {**card, "status": "open", "owner": None}, None, "open", agent=a.agent):
        sys.exit("p8: the card %s is drawn in commit %s, but the board took a card of that name meanwhile. Run p8 init-board." % (a.card, commit))
    sync()
    print("cut %s in commit %s: it is drawn in %s and open on the board. Put an agent on it: p8 claim %s --agent <agent>" % (a.card, commit, PATH, a.card))
    for h in held_elsewhere(a.card, surface, all_cards()):
        print("queued behind %s: the module %s is held by %s on that card, and a module has one holder at a time." % (h.card, h.module, h.holder))
