"""Tidying: the workspace gives up what every ended card held, so it does not keep a checkout and a scratch space
for every card ever opened. A lease ends with the holding, so what an ended card left behind is nobody's. [LEASE-1]"""
from __future__ import annotations

import os

from p8lib.gitio import P8DIR, git
from p8lib.delivery.scratch import SCRATCH, cards, ledger, release

VIEW = os.path.join(P8DIR, "view")

ENDED = ("done", "parked")  # a card in hand, one waiting in its holder's name and one open after a hand-back are not ended

def ended_cards() -> dict[str, str]:
    """The status of every card on the board that has ended. A card in someone's hands keeps its copies whatever
    their age, and so does one open with nobody on it: a hand-back comes mid-edit and the copies are for whoever
    takes the card next."""
    return {cid: str(c["status"]) for cid, c in cards().items() if c.get("status") in ENDED}

def made_for(where: str) -> set[str]:
    """The cards this workspace has something under a folder for, read off the name of each entry."""
    if not os.path.isdir(where):
        return set()
    return {n[:-5] if n.endswith(".json") else n for n in os.listdir(where)}

def unview(card: str) -> None:
    """Give up one card's view checkout through Git, so no administrative file of the repository goes stale. A view
    is a checkout of a commit with finished files laid over it and holds no work of its own: p8 try makes it again."""
    git("worktree", "remove", "--force", os.path.join(VIEW, card), check=False)

def unspace(card: str, status: str) -> bool:
    """Give up one card's scratch space, and answer whether it went. A done card's work is committed, so
    most copies left in its space are stale snapshots of a commit; one that is not is moved aside and named. A parked card is taken up again and p8 claim tells
    its next holder what is open there, so one with files open keeps them and only an empty space goes."""
    if status == "parked" and ledger(card):
        return False
    release(card)
    return True

def tidy() -> tuple[int, int, int]:
    """Clear the view checkout and the scratch space of every ended card: how many checkouts went, how many spaces
    went, and how many spaces were kept. Nothing of a card in someone's hands is read, moved or removed."""
    ended = ended_cards()
    views = sorted(made_for(VIEW) & set(ended))
    for card in views:
        unview(card)
    if views:
        git("worktree", "prune")  # a checkout a person removed by hand leaves its registration behind
    spaces = sorted(made_for(SCRATCH) & set(ended))
    gone = [c for c in spaces if unspace(c, ended[c])]
    return len(views), len(gone), len(spaces) - len(gone)

def tidied() -> None:
    """Clear what the ended cards left and say what went. A workspace that is already tidy says nothing."""
    views, spaces, kept = tidy()
    if not (views or spaces):
        return
    print("tidied what ended: %d view checkout(s) and %d scratch space(s) of done or parked cards given up." % (views, spaces))
    if kept:
        print("%d ended card(s) keep a scratch space: a parked card with files open keeps them for whoever takes it up." % kept)
