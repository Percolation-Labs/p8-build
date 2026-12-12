"""The command line: every command with its arguments, and the one place they are parsed.

Uses: gitio, settings, sync, clauses, check, claim, delivery, heliograph, export.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    board_commands() -> list[Command]
        The board: cards, boxes and what agents do on them.
    bus_commands() -> list[Command]
        Heliograph: the record channel and the signal channel.
    trunk_commands() -> list[Command]
        The trunk: checks, clauses, settings and delivery.
    main() -> None
        Read the command line and run the command it names.
"""
from p8 import (  # noqa: F401
    Option,
    Command,
    A,
    board_commands,
    bus_commands,
    trunk_commands,
    main)
