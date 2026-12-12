"""The same record on every device: fetch, replay what only this device has, push.

Uses: gitio.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    has_origin() -> bool
        Whether there is an origin to share with, and the tool is not told to stay offline.
    unmoved_files(commit: str, onto: str) -> dict[str, str] | None
        The files one board event changes, or None if any of them is no longer what the event started from.
    replay(mine: str, theirs: str, dropped: list[str]) -> str
        Both sides moved.
    take_in(mine: str | None, theirs: str, dropped: list[str]) -> bool
        Make the local board hold what origin has.
    push_board(mine: str) -> bool
        Push the board.
    sync() -> list[str]
        Bring in the board from origin, replay what only this device has on top of it, and push.
    cmd_sync(a: Args) -> None
        Bring the board in step with origin and say which messages were dropped.
"""
from p8 import (  # noqa: F401
    has_origin,
    unmoved_files,
    replay,
    take_in,
    push_board,
    sync,
    cmd_sync)
