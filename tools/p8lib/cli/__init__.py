"""The command line: every command with its arguments, and the one place they are parsed."""
from __future__ import annotations

import argparse, os, signal, sys, time
from typing import Callable, NoReturn, TextIO

from p8lib.gitio import ENTRY, RUNNING, Args, Json, REMOTE, tip
from p8lib.settings import cmd_set
from p8lib.sync import cmd_sync, delivered, sync
from p8lib.check import cmd_check, core_says
from p8lib.claim import cmd_commit, cmd_done, cmd_need, cmd_test
from p8lib.claim.board import cmd_init_board
from p8lib.claim.taking import cmd_needs
from p8lib.claim.waits import installed_answers, passed_on
from p8lib.claim.asking import worked
from p8lib.claim.working import at_work
from p8lib.delivery import cmd_find_break, cmd_pr, cmd_verify
from p8lib.delivery.following import cmd_follow
import p8lib.delivery.written  # registers how p8 set puts the config in the shared folder, as p8 cut once did
from p8lib.heliograph import cmd_progress, cmd_say
from p8lib.heliograph.roster import ROLES, cmd_roster
from p8lib.export.state import cmd_status

Option = tuple[str, dict[str, Json]]  # one argument of a command, as argparse takes it

Command = tuple[str, Callable[[Args], None], list[Option]]

A: Option = ("--agent", {"required": True})

TOLD = {"who": "where each path falls: its module, the card that works in it and who holds the file",
        "hear": "the messages of the record, oldest first",
        "settings": "every setting with its value, what it means and what enforces it"}  # what the core answers alone, with its own words

def told(command: list[str], asked: list[str]) -> None:
    """A command the core answers alone: its words go to p8b as they came, and what p8b prints, and how it ends, is
    passed on. who is asked for in words, since p8b answers the tool itself in JSON. An installed p8 is asked as
    this one was."""
    words = command[:1] + ["--plain"] * (command[0] == "who") + command[1:]
    passed_on(core_says(words, or_installed=True) or installed_answers(asked))

def handed(words: list[str], a: Args, after: list[str] = []) -> NoReturn:
    """Have p8b do a command on a card, its output passed on as it comes, and end as it ends. Where no p8b here knows
    it, the installed release does the command."""
    seen = worked(time.time())
    sys.stdout.flush()
    r = core_says(words + ["--agent", a.agent or "", "--tool", os.path.dirname(os.path.dirname(RUNNING)), "--entry", ENTRY]
                  + ["--worked", seen] * bool(seen) + after, stream=True)
    if r is None:
        installed_answers(sys.argv[1:])
    sys.stdout.write(r.stdout or "")
    sys.stderr.write(r.stderr or "")
    sys.exit(r.returncode)

def cmd_open(a: Args) -> None:
    """Open files of a card's modules in its scratch space, once the lease grants each: a copy of the shared file at
    the same path, or a new file. With --close, close them without putting them and give their leases back; one the
    card put goes back to the trunk's version, and the copy is kept aside. With --wait, wait for files or cards
    refused, woken when they free, and with --look look once: either says what it waits for, an open copy or a card
    in hand, and names two cards that wait on each other. p8b does it."""
    handed(["open", a.card, *a.paths] + ["--wait"] * a.wait + ["--look"] * a.look + ["--close"] * a.close + ["--every", str(a.every)], a)

def cmd_try(a: Args) -> None:
    """Run a command over the card's scratch files and everyone else's finished files, without putting anything:
    p8 try <card> --agent <you> -- <command>. It runs in a view outside the shared folder, the last commit with the
    finished files others put and this card's copies laid over it, and ends as the command ends. Where the project
    holds the tool, p8 in the view is the view's own. With no command it prints where the view is. p8b does it."""
    handed(["try", a.card], a, ["--", *a.command] if a.command else [])

def cmd_put(a: Args) -> None:
    """Put every open file of the card that differs from the shared one into the shared folder in one step, all or
    nothing, once the lease grants each module, file and contract it changes; refused whole for a file over a cap, one
    edited in place since it was opened, or a file of .p8 this p8 could not read. p8b does it."""
    handed(["put", a.card], a)

def cmd_cut(a: Args) -> None:
    """Cut a card in one step: draw it in the schematic, commit that one change with the subject card: <title>, and
    open it on the board. The cards that are done leave the drawing in the same commit, all but the founding cards.
    It refuses a module that is not drawn, a card that exists or that the last commit draws already, and any card
    while the board is at 20 open cards or at flow.max_open_needs: it then names the batch to answer first, and p8
    needs --take, which no cap stops, still puts needs on a card. A drawing that cannot reach the shared folder moves
    no trunk. p8b does it."""
    handed(["cut", a.card, "--module", a.module, "--title", a.title, "--surface", a.surface]
           + ["--accept", a.accept] * bool(a.accept) + ["--after", a.after] * bool(a.after), a)

def cmd_claim(a: Args) -> None:
    """Take a card and with it every module in its surface, or with --module and --why grow a card you hold by one
    module. The first to reach the board holds it and any other is told who does. It is refused when the card is
    done, while a module is held on a lease that still runs, and while the founding is not accepted. A claim prints
    the box and what the card says: what to do, its rule and what closes it. p8b does it."""
    handed(["claim", a.card] + ["--module", a.module, "--why", a.why or ""] * bool(a.module), a)

def cmd_park(a: Args) -> None:
    """Take a card off the board onto the roadmap: work nobody does now belongs there. A card in hand stays. With
    --open it is handed back to the board instead, open with no holder: by its holder at any time, by anyone once
    the holder is past a declared step and silent past flow.card_minutes. p8b does it."""
    handed(["park", a.card, "--why", a.why] + ["--open"] * a.open, a)

def board_commands() -> list[Command]:
    """The board: cards, boxes and what agents do on them."""
    return [
        ("init", cmd_init_board, []),
        ("cut", cmd_cut, [("card", {}), A, ("--module", {"required": True}), ("--title", {"required": True}), ("--surface", {"required": True}), ("--accept", {"default": None}), ("--after", {"default": None})]),
        ("park", cmd_park, [("card", {}), ("--why", {"required": True}), ("--agent", {"default": None}),
                             ("--open", {"action": "store_true", "help": "hand the card back to the board, open: its holder at any time, anyone once the holder is silent"})]),
        ("claim", cmd_claim, [("card", {}), A, ("--module", {"default": None}), ("--why", {"default": None})]),
        ("need", cmd_need, [("path", {}), A, ("--why", {"required": True})]),
        ("needs", cmd_needs, [("--all", {"action": "store_true"}), ("--json", {"action": "store_true"}), ("--take", {"nargs": "?", "const": "", "default": None, "metavar": "PATH"}),
                              ("--card", {"default": None}), ("--need", {"default": None}), ("--close", {"nargs": "+", "default": None, "metavar": "NEED"}),
                              ("--commit", {"default": None}), ("--why", {"default": None}), ("--agent", {"default": None})]),
        ("open", cmd_open, [("card", {}), ("paths", {"nargs": "+"}), A, ("--wait", {"action": "store_true"}), ("--look", {"action": "store_true"}),
                               ("--every", {"type": float, "default": 2.0}), ("--close", {"action": "store_true"})]),
        ("try", cmd_try, [("card", {}), A]),
        ("put", cmd_put, [("card", {}), A]),
        ("commit", cmd_commit, [("card", {}), A, ("-m", {"dest": "message", "required": True}), ("--clauses", {"default": ""}), ("--verify", {"action": argparse.BooleanOptionalAction, "default": True}), ("--leave-unowned", {"action": "store_true"})]),
        ("test", cmd_test, [("module", {}), A]),
        ("done", cmd_done, [("card", {}), A]),
        ("sync", cmd_sync, []),
        ("status", cmd_status, [("--json", {"action": "store_true"}), ("--cards", {"action": "store_true"}), ("--all", {"action": "store_true"}), ("--parked", {"action": "store_true"})]),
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
        ("check", cmd_check, [("--clauses", {"nargs": "?", "const": "", "default": None, "metavar": "MODULE",
                                             "help": "every live clause with its text, or a module's or prefix's, and how many were superseded"})]),
        ("find-break", cmd_find_break, [("--good", {"default": None}), ("--tests", {"default": "tests"})]),
        ("follow", cmd_follow, []),
        ("verify", cmd_verify, [("--agent", {"default": "p8"})]),
        ("set", cmd_set, [("key", {}), ("value", {})]),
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

ACTS = (("claim", "module", "extend"), ("park", "open", "hand-back"), ("open", "wait", "wait"), ("open", "look", "wait"), ("open", "close", "drop"))  # an option that does what a command that went did, by the name the signs of work know

def acted(a: argparse.Namespace) -> argparse.Namespace:
    """The command as the signs of work know it, where an option of one does what a command that went did."""
    for cmd, option, old in ACTS:
        if a.cmd == cmd and getattr(a, option, None):
            a.cmd = old
    return a

GONE = {"decide": 'p8 say note --agent <you> --text "<the choice, and why>"',
        "delta": "git status, and p8 who <path>... for where each file falls",
        "events": "p8 hear, or p8 status --json",
        "export-board": "p8 status --json, and p8 hear for the record",
        "board": "p8 status --cards, and --all for the finished cards too",
        "roadmap": "p8 status --parked",
        "init-board": "p8 init, inside the project and with nothing after it",
        "guard": "p8 init, inside the project and with nothing after it: it installs the guard too",
        "extend": 'p8 claim <card> --module <module> --agent <you> --why "..."',
        "wait": "p8 open <card> <path>... --agent <you> --wait, and --look to look once",
        "drop": "p8 open <card> <path>... --agent <you> --close",
        "hand-back": 'p8 park <card> --open --agent <you> --why "..."',
        "clauses": "p8 check --clauses [module-or-prefix]",
        "take": "p8 needs --take <path> --agent <you>, or p8 needs --take --need <id> --agent <you>",
        "close-need": "p8 needs --close <need>... --agent <you> --commit <hash>, or --why \"<reason>\""}  # a command that went, with what does its work now, answered for one release

def gone(argv: list[str]) -> None:
    """A command that went ends here, with what to use instead."""
    if argv[:1] and argv[0] in GONE:
        sys.exit("p8: there is no command %s any more. Use: %s" % (argv[0], GONE[argv[0]]))

def core_words(argv: list[str]) -> list[str] | None:
    """The words of a command the core answers alone, or None: p8 check --clauses is p8b clauses."""
    if argv[:2] == ["check", "--clauses"]:
        return ["clauses"] + argv[2:]
    return argv if argv and argv[0] in TOLD else None

def run(argv: list[str]) -> None:
    """Parse the command line and run the command it names. A command that went is answered with what to use instead."""
    gone(argv)
    if (words := core_words(argv)) is not None:
        with at_work(Args(cmd=words[0], agent=dict(zip(words, words[1:])).get("--agent"))):  # a sign of its holder, as every command is
            told(words, argv)
    cut = argv.index("--") if "--" in argv else len(argv)  # what follows -- is a command for p8 try, word for word
    p = parser()
    a = acted(words_left(p, *p.parse_known_args(argv[:cut])))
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
