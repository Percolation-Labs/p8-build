"""What only this tool can tell p8b when it asks for a lease: when each card's scratch space last changed here."""
from __future__ import annotations

from p8lib.record import all_cards
from p8lib.claim.signs import worked_here

def worked(now: float) -> str:
    """When the scratch space of each card in hand last changed on this machine, which only this tool can see, as
    p8b's --worked reads it."""
    times = [(cid, worked_here(cid, now)) for cid, c in sorted(all_cards().items()) if c.get("status") == "doing"]
    return ",".join("%s=%.3f" % (cid, t) for cid, t in times if t)
