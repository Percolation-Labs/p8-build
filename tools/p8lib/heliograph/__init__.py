"""Heliograph: say and hear on the record channel, and flashes on the signal channel that are not kept.

Uses: gitio, record, sync.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    flashes_at(commit: str | None) -> dict[str, tuple[str, Json]]
        Every flash a commit of the signal channel holds: its path, with its blob and what it says.
    latest_flashes(*commits: str | None) -> dict[str, str]
        The newest flash of each agent across these commits, as path and blob.
    signals() -> dict[str, Json]
        The latest flash from each agent of this project.
    signal(agent: str, **fields: Json) -> None
        Overwrite this agent's flash.
    cmd_say(a: Args) -> None
        Publish one message on Heliograph, the message bus, on its record channel.
    cmd_hear(a: Args) -> None
        Read Heliograph's record channel: every message for this project, oldest first, narrowed by kind, by who it is for, or to the last few.
    cmd_progress(a: Args) -> None
        An agent says how far along a card is: which step of how many, and a few words.
"""
from p8 import (  # noqa: F401
    NOW,
    NOW_REMOTE,
    flashes_at,
    latest_flashes,
    signals,
    signal,
    cmd_say,
    cmd_hear,
    cmd_progress)
