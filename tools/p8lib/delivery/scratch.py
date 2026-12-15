"""The scratch space of a card: where its files are edited, as p8b open, put and try keep it. What else of the tool
reads it reads it here."""
from __future__ import annotations

import json, os
from dataclasses import asdict, dataclass

from p8lib.gitio import P8DIR, PROJECT, git, tip
from p8lib.record import Card
from p8lib.delivery.clearing import clear_all

SCRATCH = os.path.join(P8DIR, "scratch")

GONE = "gone"                      # what a card put in place of a file it removed

@dataclass(frozen=True)
class Open:
    """One file a card has open. base is the shared version it was opened from, None for a new file. put is what
    the card last put in the shared folder and has not committed yet, None when it put nothing."""
    base: str | None
    put: str | None

def space(card: str) -> str:
    """The folder a card edits in. Git never tracks it, and it is laid out with the paths of the project."""
    return os.path.join(SCRATCH, card)

def ledger(card: str) -> dict[str, Open]:
    """Every file a card has open."""
    path = space(card) + ".json"
    if not os.path.exists(path):
        return {}
    with open(path) as f:
        return {p: Open(**o) for p, o in json.load(f).items()}

def keep(card: str, book: dict[str, Open]) -> None:
    """Write down what a card has open, whole or not at all."""
    os.makedirs(SCRATCH, exist_ok=True)
    with open(space(card) + ".new", "w") as f:
        json.dump({p: asdict(o) for p, o in sorted(book.items())}, f, indent=1)
    os.replace(space(card) + ".new", space(card) + ".json")

def release(card: str) -> list[str]:
    """Give up everything a card has open. Its ledger and its copies go, the shared folder keeps what the card put
    there, and the paths released are answered. A card that has ended holds nothing: what it left behind may not
    stand in the way of another agent. A file the trunk does not hold is moved aside and named, never deleted."""
    book = ledger(card)
    clear_all(space(card), {p: o.base for p, o in book.items()})
    if os.path.exists(space(card) + ".json"):
        os.unlink(space(card) + ".json")
    return sorted(book)

def cards() -> dict[str, Card]:
    """Every card on the board, read with two calls to Git, because a put has to be quick."""
    t = tip()
    names = git("ls-tree", "--full-tree", "--name-only", t, "%s/cards/" % PROJECT, check=False).stdout.split() if t else []
    text = git("show", *("%s:%s" % (t, n) for n in names)).stdout if names else ""
    out: dict[str, Card] = {}
    at, read = 0, json.JSONDecoder()
    for n in names:
        out[os.path.basename(n)[:-5]], end = read.raw_decode(text, at)
        at = len(text) - len(text[end:].lstrip())
    return out
