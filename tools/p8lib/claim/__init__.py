"""What an agent does with a card: claim it, grow it, commit inside it, close it.

Uses: gitio, record, sync, jurisdiction.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    surface_of(drawn: Card, cur: Card) -> list[str]
        The modules a card works on: the ones the schematic gives it, then the ones it was extended into.
    cmd_init_board(a: Args) -> None
        Open a card on the board for each card in the schematic, and give each card the surface the schematic gives it.
    cmd_board(a: Args) -> None
        The cards on the board with their holders, and the ones in nobody's hands.
    cmd_park(a: Args) -> None
        Take a card off the board.
    cmd_roadmap(a: Args) -> None
        The cards that wait, each with the reason it waits.
    occupied(a: Args, holder: str | None) -> None
        Record that a card was found in other hands, say so and end with status 3.
    cmd_claim(a: Args) -> None
        Take a card.
    cmd_extend(a: Args) -> None
        Grow the surface of a card you hold by one module.
    cmd_who(a: Args) -> None
        Where a path falls: its module, and the card and holder if a card has that module in its surface.
    cmd_need(a: Args) -> None
        Record that the work needs something outside the box.
    cmd_delta(a: Args) -> None
        What Git sees against what the board says: every changed file with the module and the card it falls under, in groups.
    cmd_commit(a: Args) -> None
        Commit the changed files inside the card's box, and nothing else.
    run_tests(target: str) -> tuple[int, float, str]
        Run pytest on a target in the project: its status, the seconds it took and what it printed.
    cmd_test(a: Args) -> None
        Run the contract tests of one module and record the run.
    cmd_done(a: Args) -> None
        Close a card.
    cmd_audit(a: Args) -> None
        Every file an agent committed outside the box of the card its commit names.
    cmd_decide(a: Args) -> None
        An agent records a choice it made on its own, so the supervisor can review it at the retro.
"""
from p8 import (  # noqa: F401
    surface_of,
    cmd_init_board,
    cmd_board,
    cmd_park,
    cmd_roadmap,
    occupied,
    cmd_claim,
    cmd_extend,
    cmd_who,
    cmd_need,
    cmd_delta,
    cmd_commit,
    run_tests,
    cmd_test,
    cmd_done,
    cmd_audit,
    cmd_decide)
