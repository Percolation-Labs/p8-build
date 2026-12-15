"""What the core is asked: p8b judges and this passes on what it says. The check is the first that asks."""
from __future__ import annotations

import os, subprocess, sys
from typing import NoReturn

from p8lib.gitio import Args, ROOT, RUNNING
from p8lib.gitio.home import beside, builds, installed as installed_at

BUILD_IT = "Build it beside the tool with: dune build --root core"

HANDED_ON = "P8_HANDED_ON"  # set for the p8 that was asked in this one's place, so none hands the question on again

def own(stream: object) -> bool:
    """Whether a stream is a file of this process a program it starts can write to, and not text kept in memory."""
    try:
        return isinstance(getattr(stream, "fileno")(), int)
    except (AttributeError, OSError, ValueError):
        return False

def core_says(words: list[str], given: str | None = None, or_installed: bool = False, stream: bool = False) -> "subprocess.CompletedProcess[str] | None":
    """What the p8b that came with this tool answers to a command about this project. One that is built for another
    machine, or too old to know these words, is passed over for the next one, and with none the answer is None. A
    question that only reads the board may also go to the p8b installed here. A verdict may not: it is this tool's.
    With stream, what it prints goes out as it comes, where this command's output is a file, and it reads this command's input."""
    for found in builds(RUNNING) + [installed_at("p8b") or ""] * or_installed:
        r = said_by(found, words, given, stream) if os.access(found, os.X_OK) else None
        if r is not None and (stream or not (r.returncode == 2 and ("unknown or incomplete option --" in r.stderr or "unknown command" in r.stderr))):
            return r
    return None

def said_by(p8b: str, words: list[str], given: str | None, stream: bool) -> "subprocess.CompletedProcess[str] | None":
    """What one p8b answers, None when it does not run here."""
    env = dict(os.environ)
    env.setdefault("P8_PACKS", os.path.join(beside(RUNNING), "core", "packs"))  # a p8b a verification kept stands beside none
    out = lambda f: None if stream and own(f) else subprocess.PIPE
    try:
        return subprocess.run([p8b, words[0], "--project", ROOT, *words[1:]], text=True, env=env, input=None if stream else given or "",
                              stdout=out(sys.stdout), stderr=out(sys.stderr))
    except OSError:
        return None

def installed(words: list[str], given: str = "") -> "subprocess.CompletedProcess[str] | None":
    """What the p8 installed on this machine answers to the same command, or None when there is none or it was asked
    already."""
    p8 = None if os.environ.get(HANDED_ON) else installed_at("p8")
    return subprocess.run([p8, *words], cwd=ROOT, capture_output=True, text=True, input=given, env=dict(os.environ, **{HANDED_ON: "1"})) if p8 else None

def passed_on(r: "subprocess.CompletedProcess[str]") -> NoReturn:
    """End a command with what another program answered to it, word for word."""
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    sys.exit(r.returncode)

OLDER = {("status", "--cards"): "board", ("status", "--parked"): "roadmap", ("needs", "--take"): "take", ("needs", "--close"): "close-need",
         ("check", "--clauses"): "clauses", ("claim", "--module"): "extend", ("open", "--wait"): "wait", ("open", "--look"): "wait",
         ("open", "--close"): "drop", ("park", "--open"): "hand-back"}  # a command as a release before its merge knew it: the option goes, but --look stays

def older(command: list[str]) -> list[str] | None:
    """The words a release that does not know this form of a command knows it by, or None when it has no other."""
    if command == ["init"]:
        return ["init-board"]
    for (name, option), was in OLDER.items():
        if command[:1] == [name] and option in command:
            return [was] + [w for w in command[1:] if w != option or w == "--look"]
    return None

def installed_answers(command: list[str]) -> NoReturn:
    """End a command this tool can ask nobody about: the installed release answers the whole of it in its own words, or
    one line says what to do. A release that refuses the words of a merged command, as argparse does with status 2, is
    asked again by the name it knew."""
    r = installed(command)
    if r is not None and r.returncode == 2 and older(command):
        r = installed(older(command) or [])
    if r is None:
        sys.exit("p8: no p8b that runs here and knows this tool's questions came with it, and no release of p8 is installed to ask instead. " + BUILD_IT)
    print("p8: no p8b came with this tool that runs here, so the installed release answers", file=sys.stderr)
    passed_on(r)

def asked(words: list[str]) -> "subprocess.CompletedProcess[str]":
    """What p8b check answers, one line for each problem. With no p8b to ask, the tool stops and says what to do."""
    return core_says(["check", "--plain", *words]) or sys.exit(
        "p8: nothing was checked, because no p8b that runs here and knows this check came with the tool. " + BUILD_IT)

def cmd_check(a: Args) -> None:
    """Judge the project against its schematic and settings: jurisdiction, arrows, every crossing the code shows
    against the topology, the cap on gating tests, the caps on files and functions, and whether the host will load the
    project's workflows. The core judges, as p8b check, and this passes on what it prints and how it ends. It only
    reads. A check that judged no file of the project fails. Given -C DIR, as p8 check -C DIR, it judges the project at DIR, whatever GIT_DIR says."""
    r = asked([])
    sys.stdout.write(r.stdout)
    sys.stderr.write(r.stderr)
    sys.exit(r.returncode)

def over_the_caps(files: list[str], root: str) -> list[str]:
    """What the caps say about these files alone, as they are in the folder they are edited in: what p8 check will say
    of them once they are shared, asked before."""
    r = asked(["--caps-in", root, "--only", "\n".join(files)]) if files else None
    if r is None or r.returncode == 0:
        return []
    return r.stdout.splitlines() or sys.exit(r.stderr.strip())
