"""The command line: every command with its arguments, and the one place they are parsed."""
from __future__ import annotations

import argparse, sys
from typing import Callable

from p8lib.gitio import Args, Json, REMOTE, tip
from p8lib.settings import cmd_set, cmd_settings
from p8lib.sync import cmd_sync, sync
from p8lib.clauses import cmd_clauses
from p8lib.check import cmd_check
from p8lib.claim import (
    cmd_audit, cmd_claim, cmd_commit, cmd_decide, cmd_delta, cmd_done, cmd_extend, cmd_need, cmd_test, cmd_who)
from p8lib.claim.board import cmd_board, cmd_init_board
from p8lib.claim.cutting import cmd_cut
from p8lib.claim.parking import cmd_park, cmd_roadmap, hand_back
from p8lib.claim.taking import cmd_needs, cmd_take
from p8lib.claim.working import at_work
from p8lib.delivery import cmd_find_break, cmd_guard, cmd_pr, cmd_verify
from p8lib.delivery.following import cmd_follow
from p8lib.delivery.scratch import cmd_drop, cmd_open, cmd_put
from p8lib.delivery.view import cmd_try
from p8lib.heliograph import cmd_hear, cmd_progress, cmd_say
from p8lib.heliograph.roster import ROLES, cmd_roster
from p8lib.export import cmd_events, cmd_export_board, cmd_retro
from p8lib.export.agents import agent_lines
from p8lib.export.state import cmd_state_file, cmd_status, state

Option = tuple[str, dict[str, Json]]  # one argument of a command, as argparse takes it

Command = tuple[str, Callable[[Args], None], list[Option]]

A: Option = ("--agent", {"required": True})

def cmd_hand_back(a: Args) -> None:
    """Hand a card back to the board, by its holder at any time or by anyone once that holder has given no sign past
    flow.card_minutes. The card returns to open and its modules are free, so one stopped agent cannot hold a module for
    good. The next agent to claim it is told who handed it back, why, and the step its holder last flashed."""
    held = [h for h in state()["agents"] if h.get("card") == a.card and h.get("state") != "finished"]
    hand_back(a, held[0] if held else {})

def cmd_board_and_agents(a: Args) -> None:
    """The cards on the board with their holders, then a fault line for everything that waits on someone, then every
    agent as p8 status says it: working, blocked, finished or stopped. Under a card: what closes it when it is in play,
    the card it is queued behind, or the cards it waits on. Finished cards are one line, and --all lists them too."""
    cmd_board(a)
    for said, _ in agent_lines(state()):
        print(said)

def board_commands() -> list[Command]:
    """The board: cards, boxes and what agents do on them."""
    return [
        ("init-board", cmd_init_board, []),
        ("board", cmd_board_and_agents, [("--all", {"action": "store_true"})]),
        ("cut", cmd_cut, [("card", {}), A, ("--module", {"required": True}), ("--title", {"required": True}), ("--surface", {"required": True}), ("--accept", {"default": None}), ("--after", {"default": None})]),
        ("hand-back", cmd_hand_back, [("card", {}), A, ("--why", {"required": True})]),
        ("park", cmd_park, [("card", {}), ("--why", {"required": True}), ("--on", {"default": None}), ("--agent", {"default": None})]),
        ("roadmap", cmd_roadmap, []),
        ("claim", cmd_claim, [("card", {}), A]),
        ("extend", cmd_extend, [("card", {}), ("module", {}), A, ("--why", {"required": True})]),
        ("who", cmd_who, [("path", {})]),
        ("delta", cmd_delta, [("--agent", {"default": None})]),
        ("need", cmd_need, [("path", {}), A, ("--why", {"required": True})]),
        ("needs", cmd_needs, [("--all", {"action": "store_true"}), ("--json", {"action": "store_true"})]),
        ("take", cmd_take, [("path", {"nargs": "?"}), A, ("--card", {"default": None}), ("--need", {"default": None})]),
        ("open", cmd_open, [("card", {}), ("paths", {"nargs": "+"}), A]),
        ("try", cmd_try, [("card", {}), A]),
        ("drop", cmd_drop, [("card", {}), ("paths", {"nargs": "+"}), A]),
        ("put", cmd_put, [("card", {}), A]),
        ("commit", cmd_commit, [("card", {}), A, ("-m", {"dest": "message", "required": True}), ("--clauses", {"default": ""}), ("--verify", {"action": argparse.BooleanOptionalAction, "default": None}), ("--leave-unowned", {"action": "store_true"})]),
        ("test", cmd_test, [("module", {}), A]),
        ("done", cmd_done, [("card", {}), A]),
        ("decide", cmd_decide, [A, ("--what", {"required": True}), ("--why", {"required": True})]),
        ("retro", cmd_retro, [("--close", {"action": "store_true"})]),
        ("sync", cmd_sync, []),
        ("status", cmd_status, [("--json", {"action": "store_true"})]),
        ("export-board", cmd_export_board, []),
        ("state-file", cmd_state_file, [("--parent", {"default": None}), ("--changed", {"nargs": "*", "default": []})]),
        ("events", cmd_events, []),
        ("audit", cmd_audit, []),
    ]

def bus_commands() -> list[Command]:
    """Heliograph: the record channel and the signal channel."""
    return [
        ("say", cmd_say, [("kind", {}), A, ("--text", {"default": ""}), ("--to", {"default": None}), ("--card", {"default": None}), ("fields", {"nargs": "*"})]),
        ("hear", cmd_hear, [("--kind", {"default": None}), ("--to", {"default": None}), ("--last", {"type": int, "default": 20})]),
        ("progress", cmd_progress, [("card", {}), A, ("--step", {"type": int, "required": True}), ("--of", {"type": int, "required": True}), ("--note", {"default": ""}), ("--minutes", {"type": int, "default": None})]),
        ("roster", cmd_roster, [("--agent", {"default": None}), ("--role", {"choices": ROLES, "default": None}), ("--at", {"default": None}), ("--was", {"default": None})]),
    ]

def trunk_commands() -> list[Command]:
    """The trunk: checks, clauses, settings and delivery."""
    return [
        ("check", cmd_check, []),
        ("clauses", cmd_clauses, [("name", {"nargs": "?", "metavar": "module-or-prefix"})]),
        ("find-break", cmd_find_break, [("--good", {"default": None}), ("--tests", {"default": "tests"})]),
        ("follow", cmd_follow, []),
        ("verify", cmd_verify, [("--agent", {"default": "p8"})]),
        ("settings", cmd_settings, []),
        ("set", cmd_set, [("key", {}), ("value", {})]),
        ("guard", cmd_guard, []),
        ("pr", cmd_pr, [("name", {}), ("--title", {"required": True}), ("--body", {"required": True})]),
    ]

def main() -> None:
    """Read the command line and run the command it names."""
    p = argparse.ArgumentParser(prog="p8")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, fn, options in board_commands() + bus_commands() + trunk_commands():
        doc = " ".join((fn.__doc__ or "").split())  # a command explains itself once, in its docstring
        sp = sub.add_parser(name, help=doc.split(". ")[0], description=doc)
        for arg, kw in options:
            sp.add_argument(arg, **kw)
        if "--agent" not in [arg for arg, _ in options]:
            sp.add_argument("--agent", default=None, help="not needed: taken so that an agent can give its name to every command")
        sp.set_defaults(fn=fn)
    argv = sys.argv[1:]
    cut = argv.index("--") if "--" in argv else len(argv)  # what follows -- is a command for p8 try, word for word
    a = p.parse_args(argv[:cut])
    a.command = argv[cut + 1:]
    before = tip()
    try:
        at_work(a)  # every command on a card is a sign of its holder, and tells one whose card was taken
        a.fn(a)
    finally:
        if tip() not in (before, tip(REMOTE)):  # the command left an event origin lacks: it is pushed here, whatever the
            sync()                               # command, so no command has to remember to and a reader is never behind
