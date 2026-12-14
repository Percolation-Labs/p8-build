"""The command line: every command with its arguments, and the one place they are parsed."""
from __future__ import annotations

import argparse, os, signal, sys
from typing import Callable, TextIO

from p8lib.gitio import Args, Json, REMOTE, tip
from p8lib.settings import cmd_set
from p8lib.sync import cmd_sync, delivered, sync
from p8lib.check import cmd_check, core_says
from p8lib.claim import (
    cmd_claim, cmd_commit, cmd_delta, cmd_done, cmd_extend, cmd_need, cmd_test)
from p8lib.claim.board import cmd_board, cmd_init_board
from p8lib.claim.cutting import cmd_cut
from p8lib.claim.parking import cmd_park, cmd_roadmap, hand_back
from p8lib.claim.closing import cmd_close_need
from p8lib.claim.taking import cmd_needs, cmd_take
from p8lib.claim.waiting import cmd_wait
from p8lib.claim.waits import installed_answers, passed_on
from p8lib.claim.working import at_work
from p8lib.delivery import cmd_find_break, cmd_guard, cmd_pr, cmd_verify
from p8lib.delivery.following import cmd_follow
from p8lib.delivery.scratch import cmd_drop, cmd_open, cmd_put
from p8lib.delivery.view import cmd_try
from p8lib.heliograph import cmd_progress, cmd_say
from p8lib.heliograph.roster import ROLES, cmd_roster
from p8lib.export import cmd_events, cmd_export_board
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
    for line, _ in agent_lines(state(said=cmd_board(a))):
        print(line)

TOLD = {"who": "where each path falls: its module, the card that works in it and who holds the file",
        "hear": "the messages of the record, oldest first",
        "settings": "every setting with its value, what it means and what enforces it",
        "clauses": "every live clause with its text, and how many were superseded"}  # what the core answers alone, with its own words

def told(command: list[str]) -> None:
    """A command the core answers alone: its words go to p8b as they came, and what p8b prints, and how it ends, is
    passed on. who is asked for in words, since p8b answers the tool itself in JSON."""
    words = command[:1] + ["--plain"] * (command[0] == "who") + command[1:]
    passed_on(core_says(words, or_installed=True) or installed_answers(command))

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
        ("wait", cmd_wait, [("card", {}), ("things", {"nargs": "+"}), A, ("--look", {"action": "store_true"}), ("--every", {"type": float, "default": 2.0})]),
        ("delta", cmd_delta, [("--agent", {"default": None})]),
        ("need", cmd_need, [("path", {}), A, ("--why", {"required": True})]),
        ("needs", cmd_needs, [("--all", {"action": "store_true"}), ("--json", {"action": "store_true"})]),
        ("take", cmd_take, [("path", {"nargs": "?"}), A, ("--card", {"default": None}), ("--need", {"default": None})]),
        ("close-need", cmd_close_need, [("needs", {"nargs": "+", "metavar": "need"}), A, ("--commit", {"default": None}), ("--why", {"default": None})]),
        ("open", cmd_open, [("card", {}), ("paths", {"nargs": "+"}), A]),
        ("try", cmd_try, [("card", {}), A]),
        ("drop", cmd_drop, [("card", {}), ("paths", {"nargs": "+"}), A]),
        ("put", cmd_put, [("card", {}), A]),
        ("commit", cmd_commit, [("card", {}), A, ("-m", {"dest": "message", "required": True}), ("--clauses", {"default": ""}), ("--verify", {"action": argparse.BooleanOptionalAction, "default": None}), ("--leave-unowned", {"action": "store_true"})]),
        ("test", cmd_test, [("module", {}), A]),
        ("done", cmd_done, [("card", {}), A]),
        ("sync", cmd_sync, []),
        ("status", cmd_status, [("--json", {"action": "store_true"})]),
        ("export-board", cmd_export_board, []),
        ("state-file", cmd_state_file, [("--parent", {"default": None}), ("--changed", {"nargs": "*", "default": []})]),
        ("events", cmd_events, []),
    ]

def bus_commands() -> list[Command]:
    """Heliograph: the record channel and the signal channel."""
    return [
        ("say", cmd_say, [("kind", {}), A, ("--text", {"default": ""}), ("--to", {"default": None}), ("--card", {"default": None}), ("fields", {"nargs": "*"})]),
        ("progress", cmd_progress, [("card", {}), A, ("--step", {"type": int, "required": True}), ("--of", {"type": int, "required": True}), ("--note", {"default": ""}), ("--doing", {"default": None}), ("--minutes", {"type": int, "default": None})]),
        ("roster", cmd_roster, [("--agent", {"default": None}), ("--role", {"choices": ROLES, "default": None}), ("--at", {"default": None}), ("--was", {"default": None})]),
    ]

def trunk_commands() -> list[Command]:
    """The trunk: checks, settings and delivery."""
    return [
        ("check", cmd_check, []),
        ("find-break", cmd_find_break, [("--good", {"default": None}), ("--tests", {"default": "tests"})]),
        ("follow", cmd_follow, []),
        ("verify", cmd_verify, [("--agent", {"default": "p8"})]),
        ("set", cmd_set, [("key", {}), ("value", {})]),
        ("guard", cmd_guard, []),
        ("pr", cmd_pr, [("name", {}), ("--title", {"required": True, "help": "the decision, starting with 'ADR: '"}),
                        ("--body", {"required": True, "metavar": "FILE", "help": "the file that holds the description"})]),
    ]

class QuietPipe:
    """Standard output for a reader that may stop reading, as head does. Once the reader has closed the pipe, what is
    printed after goes nowhere instead of raising, so the command runs on to its end: a board write is never cut in
    half by a line of output that had no reader, and the sync after it still runs."""

    def __init__(self, out: TextIO) -> None:
        self.out, self.reader_left = out, False

    def write(self, s: str) -> int:
        try:
            return self.out.write(s)
        except BrokenPipeError:
            self.left()
            return len(s)

    def flush(self) -> None:
        try:
            self.out.flush()
        except BrokenPipeError:
            self.left()
            self.out.flush()  # what was held for the reader goes to the null device, so nothing is flushed at exit

    def left(self) -> None:
        """The reader is gone: the descriptor is pointed at the null device, so every later write, this process's or
        a child's that inherits it, succeeds and is dropped."""
        self.reader_left = True
        os.dup2(os.open(os.devnull, os.O_WRONLY), self.out.fileno())

    def __getattr__(self, name: str) -> object:
        return getattr(self.out, name)

def parser() -> argparse.ArgumentParser:
    """Every command, with the options it takes and its docstring as its help."""
    p = argparse.ArgumentParser(prog="p8")
    p.add_argument("--version", action="store_true", help="print the version and stop")  # p8.py answers it before a project is looked for
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, fn, options in board_commands() + bus_commands() + trunk_commands():
        doc = " ".join((fn.__doc__ or "").split())  # a command explains itself once, in its docstring
        sp = sub.add_parser(name, help=doc.split(". ")[0], description=doc)
        for arg, kw in options:
            sp.add_argument(arg, **kw)
        if "--agent" not in [arg for arg, _ in options]:
            sp.add_argument("--agent", default=None, help="not needed: taken so that an agent can give its name to every command")
        sp.set_defaults(fn=fn)
    for name, what in TOLD.items():
        sub.add_parser(name, help=what)
    return p

def lists_of(commands: list[Command]) -> dict[str, str]:
    """Each command that takes a list of words (a positional of nargs '*'), with the name of that list."""
    return {name: arg for name, _, options in commands for arg, kw in options if arg[0] != "-" and kw.get("nargs") == "*"}

def words_left(p: argparse.ArgumentParser, a: argparse.Namespace, left: list[str]) -> argparse.Namespace:
    """The words of a command's list (a positional of nargs '*') wherever they stand among its options. Before 3.13,
    argparse (3.12.3, Ubuntu 24.04's) gives that list its empty value as soon as an option follows the first word, so
    `p8 say note --agent Ada --to Bob words` left its words over as unrecognized. Words left over that are not options
    are the list's, as 3.13 reads them. Anything else left over is refused, as parse_args refuses it."""
    dest = lists_of(board_commands() + bus_commands() + trunk_commands()).get(a.cmd)
    if left and dest and not any(w.startswith("-") for w in left):
        setattr(a, dest, getattr(a, dest) + left)
    elif left:
        p.error("unrecognized arguments: %s" % " ".join(left))
    return a

def run(argv: list[str]) -> None:
    """Parse the command line and run the command it names."""
    if argv[:1] == ["decide"]:
        sys.exit("p8: there is no command decide. Record a choice with: p8 say note --agent <you> --text \"<the choice, and why>\"")
    if argv and argv[0] in TOLD:
        with at_work(Args(cmd=argv[0], agent=dict(zip(argv, argv[1:])).get("--agent"))):  # a sign of its holder, as every command is
            told(argv)
    cut = argv.index("--") if "--" in argv else len(argv)  # what follows -- is a command for p8 try, word for word
    p = parser()
    a = words_left(p, *p.parse_known_args(argv[:cut]))
    a.command = argv[cut + 1:]
    before = tip()
    try:
        with at_work(a):  # every command is a sign of its holder, and a long one beats while it runs
            a.fn(a)
    except SystemExit:
        if tip() not in (before, tip(REMOTE)):  # a command that stopped still delivers what it wrote, and says if it could not
            sync()
        raise
    if tip() not in (before, tip(REMOTE)):  # the command left an event origin lacks: it is pushed here, whatever the
        delivered()                          # command, and the command fails unless origin holds it

def main() -> None:
    """Run the command the command line names. One handler here, for every command, answers a reader that closed the
    pipe: the command finishes its work unheard and ends with the status a process stopped by SIGPIPE has, 141, unless
    it ended with a status of its own."""
    out = QuietPipe(sys.stdout)
    sys.stdout = out
    try:
        run(sys.argv[1:])
    finally:
        out.flush()
    if out.reader_left:
        sys.exit(128 + signal.SIGPIPE)
