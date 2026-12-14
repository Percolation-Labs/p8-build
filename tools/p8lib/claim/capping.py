"""The caps on the board: while too much is open, no new card is cut until a batch of it is answered, refused or merged. [PHIL-26]"""
from __future__ import annotations

import math, shlex, sys
from dataclasses import dataclass

from p8lib.gitio import schematic
from p8lib.record import all_cards, events
from p8lib.record.needs import needs
from p8lib.sync import sync
from p8lib.settings import setting
from p8lib.jurisdiction import module_of_path
from p8lib.claim.flags import unclaimed
from p8lib.claim.founding import founding

SHOWN = 5   # the most lines a batch has: enough for one sitting, and the next refusal names the next batch

@dataclass(frozen=True)
class Step:
    """One command that lowers the count: the module it works on, how many open things it deals with and which, and how
    early the oldest of them came."""
    module: str
    size: int
    age: float
    line: str

def card_steps() -> list[Step]:
    """One step for each open card, queued or not. A card in hand is being answered and a parked one is off the board.
    The founding cards come with the project and are worked in order, so they count for nothing here."""
    first: dict[str, float] = {}
    for n, e in enumerate(events()):
        first.setdefault(str(e.get("card")), n)   # the first message that names a card is the one that opened it
    apart = founding(schematic())
    return [Step(str(c.get("module")), 1, first.get(cid, 0), 'p8 claim %s --agent <agent>, or p8 park %s --why "<reason>"' % (cid, cid))
            for cid, c in all_cards().items() if c.get("status") == "open" and cid not in apart]

def need_steps(agent: str) -> list[Step]:
    """One step for each file with needs nobody has taken, and one for each such need that names no file."""
    out: list[Step] = []
    for path, ns in unclaimed(needs(), math.inf).items():   # at the end of time every need is past its minutes
        if path:
            ids = "%d need%s: %s" % (len(ns), "" if len(ns) == 1 else "s", ", ".join(n.id for n in ns))
            out.append(Step(module_of_path(path) or "", len(ns), min(n.t for n in ns), "p8 take %s --agent %s   (%s)" % (shlex.quote(path), agent, ids)))
        else:
            out += [Step("", 1, n.t, "p8 take --need %s --agent %s" % (n.id, agent)) for n in ns]
    return out

def batch(steps: list[Step]) -> list[Step]:
    """The steps to take first: those of the module with the most open, and of two alike the one that waited longest.
    They come oldest first."""
    groups: dict[str, list[Step]] = {}
    for s in steps:
        groups.setdefault(s.module, []).append(s)
    most = max(groups.values(), key=lambda g: (sum(s.size for s in g), -min(s.age for s in g)))
    return sorted(most, key=lambda s: s.age)

def refusal(what: str, key: str, steps: list[Step], how: str, loose: str) -> list[str]:
    """What a cut is told at one cap: the count, the cap, the batch to deal with first and how, or how for a batch that
    is in no module. Nothing below the cap."""
    count, cap = sum(s.size for s in steps), setting(key)
    if count < cap:
        return []
    first = batch(steps)
    where = "in the module %s" % first[0].module if first[0].module else "in no module"
    more = ["  and %d more like these" % (len(first) - SHOWN)] if len(first) > SHOWN else []
    return (["p8: the board has %d open %s and %s is %d. Nothing was cut. Deal with this batch first, the %d %s, oldest first:" % (
                count, what, key, cap, sum(s.size for s in first), where)]
            + ["  " + s.line for s in first[:SHOWN]] + more + [how if first[0].module else loose])

CARDS = "Claim a card to do it. Park one that is refused, or that another card now covers, and say which in the reason."
CLOSES = ("'Answers: <who asked> (<need>): <what>: taken in' or ': refused, <reason>'. One that an earlier commit answered, or that "
          "went stale, needs no take and no commit: p8 close-need <need> --agent <you> --commit <hash>, or --why \"<reason>\".")
NEEDS = ("The take is the cut here, and no cap stops it: it puts the needs on the card that has the module, or opens one. With "
         "--card <card> the needs of any other file join the same card. Each need closes with a line in a commit on that card, " + CLOSES)
LOOSE = ("No cap stops a take. With --card <card> these needs join one card and a commit on it answers them. Without it a commit of "
         "your own does. Each need closes with a line in that commit, " + CLOSES)

def at_cap(agent: str) -> list[str]:
    """The refusal of a cut as the board stands here, one part for each cap it is at."""
    return (refusal("cards", "flow.max_open_cards", card_steps(), CARDS, CARDS)
            + refusal("needs", "flow.max_open_needs", need_steps(agent), NEEDS, LOOSE))

def refuse_at_cap(agent: str) -> None:
    """Stop a cut while the board is at a cap, before anything is drawn. Only a refusal is worth asking origin for: what
    another machine has answered since may have made room."""
    if at_cap(agent):
        sync()
        said = at_cap(agent)
        if said:
            sys.exit("\n".join(said))
