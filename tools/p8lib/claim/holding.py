"""One holder for each contract, and how long a quiet holder keeps what it holds: what the tool still reads of that rule."""
from __future__ import annotations

from p8lib.record import Card
from p8lib.settings import raw_config
from p8lib.jurisdiction import Hold

def contracts_held_elsewhere(cid: str, contracts: list[str], cards: dict[str, Card]) -> list[Hold]:
    """The modules among these whose contract a card in play other than this one was cut with, each with who holds
    it. Sharing a module is no wait: files are leased one by one, and only a contract has one holder."""
    return [Hold(m, k, c.get("owner"), 0.0) for m in contracts for k, c in sorted(cards.items())
            if k != cid and c.get("status") == "doing" and m in (c.get("contract") or [])]

def lease_term() -> int:
    """The minutes an agent may be quiet before it counts as stopped and the leases its card holds free:
    flow.quiet_minutes."""
    found: object = raw_config().get("flow", {}).get("quiet_minutes", 10)
    return found if isinstance(found, int) and found > 0 else 10
