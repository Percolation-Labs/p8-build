"""The board as data: the export an interface draws, the retro and the counts.

Uses: gitio, record, sync, jurisdiction, clauses, heliograph.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    cmd_events(a: Args) -> None
        The record counted by kind, with the requests, collisions and commit waits.
    cmd_retro(a: Args) -> None
        What to bring to the meeting between the supervisor and the agents: everything since the last retro.
    box_overlaps(cards: dict[str, Card]) -> dict[str, list[dict[str, Json]]]
        For each card still in play, the other such cards whose boxes take in some of the same files.
    test_runs(module: str, ev: list[Event]) -> dict[str, Json]
        How often the tests of a module ran, and how the last run went.
    typical_minutes(ev: list[Event]) -> float | None
        How long a card usually takes here, from the cards already closed: the middle value of claim to done.
    card_progress(cid: str, mine: list[Event], d: BoardData) -> dict[str, Json] | None
        Where the holder says the card is: the flash on the signal channel, or failing that the last progress on the record.
    card_minutes(status: str, mine: list[Event]) -> dict[str, Json]
        How long the card has been in hand, how long it took, and how long ago anything happened on it.
    card_view(cid: str, c: Card, d: BoardData) -> dict[str, Json]
        One card as an interface needs it: who, what, where it sits in the schematic and what it touches.
    agents_view(cards: dict[str, Card]) -> list[dict[str, Json]]
        Each agent that holds a card, with the cards it is working on now.
    measures(d: BoardData) -> dict[str, Json]
        The numbers the process is judged by, counted from the record.
    cmd_export_board(a: Args) -> None
        Everything an interface needs to draw the board, as JSON on stdout.
"""
from p8 import (  # noqa: F401
    cmd_events,
    cmd_retro,
    box_overlaps,
    BoardData,
    test_runs,
    typical_minutes,
    card_progress,
    card_minutes,
    card_view,
    agents_view,
    measures,
    WORDS,
    cmd_export_board)
