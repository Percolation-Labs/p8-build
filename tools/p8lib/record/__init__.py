"""The record: the board branch, its messages and its cards. One commit per message.

Uses: gitio.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    card_path(cid: str) -> str
        Where a card is kept on the board branch.
    record(kind: str, _files: dict[str, str] | None=None, _guard: Callable[[str | None], bool] | None=None, **fields: Json) -> bool
        Add one event to the board, with any card files it changes.
    event(kind: str, **fields: Json) -> None
        Add one message to the record that changes no card.
    events() -> list[Event]
        Every message on the record for this project, oldest first.
    read_card(cid: str) -> tuple[str | None, Card | None]
        A card as the board holds it now, with the blob it was read from.
    held_card(cid: str, agent: str) -> tuple[str | None, Card]
        The card, if this agent holds it.
    write_card(cid: str, data: Card, old: str | None, kind: str, **fields: Json) -> bool
        Change a card only if it still is what the caller read.
    all_cards() -> dict[str, Card]
        Every card of this project on the board, by id.
"""
from p8 import (  # noqa: F401
    Card,
    Event,
    card_path,
    SAY,
    record,
    event,
    events,
    read_card,
    held_card,
    write_card,
    all_cards)
