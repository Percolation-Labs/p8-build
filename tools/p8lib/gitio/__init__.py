"""The repository and the project in it: where the project is, its schematic, and every call to Git."""
from __future__ import annotations

import argparse, json, os, re, shutil, subprocess, sys, time
from typing import Any

from p8lib.gitio.answers import made, told
from p8lib.gitio.home import lasting as called_by, seat
from p8lib.gitio.keeping import keepable, kept
from p8lib.gitio.objects import Objects
from p8lib.gitio.reach import DEAD, NETWORK, OWN, channels_only, limit_http, origin_in, over_ssh, ssh_with_limit

Json = Any                      # a value read from JSON: the schematic, the settings, a card or an event

Args = argparse.Namespace

Done = subprocess.CompletedProcess[str]

def now() -> float:
    """The time for every lease, event and flash: the virtual now held in the file P8_CLOCK names, when it is set, so
    a scenario run jumps over idle time and a lease keeps its real term; the clock of the machine otherwise. A set
    P8_CLOCK whose file holds no number stops the command, since a time made up would decide a lease wrongly."""
    path = os.environ.get("P8_CLOCK")
    if not path:
        return time.time()
    try:
        with open(path) as f:
            return float(f.read().strip())
    except (OSError, ValueError) as e:
        sys.exit("p8: P8_CLOCK names %s, which holds no time: %s" % (path, e))

STAND_IN = "/usr/bin"             # where macOS keeps a git that finds the real one again at every start

def past_the_stand_in(path: str, developer: list[str]) -> str:
    """PATH with the folder of the real git put just before /usr/bin. The stand-in costs more than twice what Git
    itself does, and one command of the tool starts Git many times. Nothing that is found earlier on PATH moves, so
    the python3 a person chose is still the one that runs. With no real git in any of these folders PATH is as it was."""
    real = next((b for b in (os.path.join(d, "usr", "bin") for d in developer) if os.path.isfile(os.path.join(b, "git"))), None)
    parts = path.split(os.pathsep)
    if real is None or real in parts or STAND_IN not in parts:
        return path
    at = parts.index(STAND_IN)
    return os.pathsep.join(parts[:at] + [real] + parts[at:])

def developer_folders() -> list[str]:
    """Where macOS says the real tools are: the folder a person chose, the one the system has selected, the default."""
    link = "/var/db/xcode_select_link"
    chosen = [os.environ.get("DEVELOPER_DIR", ""), os.readlink(link) if os.path.islink(link) else "", "/Library/Developer/CommandLineTools"]
    return [d for d in chosen if d]

if sys.platform == "darwin" and shutil.which("git") == os.path.join(STAND_IN, "git"):
    os.environ["PATH"] = past_the_stand_in(os.environ["PATH"], developer_folders())  # every process the tool starts inherits it

def git_out(*a: str) -> str:
    """One git command run where the tool was started, before the project is known. The tool stops outside a repository."""
    r = subprocess.run(["git", *a], capture_output=True, text=True)
    if r.returncode:
        sys.exit("p8: not inside a git repository")
    return r.stdout.strip()

def project_root() -> str:
    """The project is the nearest folder above the current one that holds .p8/schematic.json."""
    d = os.getcwd()
    while True:
        if os.path.exists(os.path.join(d, ".p8", "schematic.json")):
            return d
        up = os.path.dirname(d)
        if up == d:
            sys.exit("p8: no .p8/schematic.json here or above. Run p8 from inside a project.")
        d = up

WHERE = git_out("rev-parse", "--show-toplevel", "--absolute-git-dir", "--git-path", "objects", "--git-path", "hooks/pre-push", "--git-path", "config").split("\n")  # all in one start of Git

TOP = os.path.realpath(WHERE[0])

ROOT = os.path.realpath(project_root())

PREFIX = "" if ROOT == TOP else os.path.relpath(ROOT, TOP).replace(os.sep, "/") + "/"

P8DIR = os.path.join(WHERE[1], "p8")

os.makedirs(P8DIR, exist_ok=True)

OBJECTS = Objects(ROOT, os.path.abspath(WHERE[2]))  # what this command reads and writes without a start of Git for each

RUNNING = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "p8.py")  # the script that runs now

ENTRY = called_by(RUNNING)        # the path that calls this tool again, for good: the hook, p8b and the clean-copy check use it

SEAT = seat(RUNNING, P8DIR, TOP)  # where the tool's files lie in the repository, also when ./p8 runs the trunk's copy of them

ZERO = "0" * 40

CONFIG = os.path.abspath(WHERE[4])  # the repository's own config file, which a worktree shares

HOOK = os.path.abspath(WHERE[3])  # where Git looks for the push hook, core.hooksPath followed

GUARD = """#!/bin/sh
# Installed by p8 guard. Refuses a push to main while delivery.pull_requests is true.
exec python3 "%s" pre-push "$@"
"""                               # the push hook p8 guard installs, with the script a person runs

SHORT = 20                        # how many commits are followed one by one before Git is asked about the whole history

LOCK_TRIES = 300                  # thirty seconds: longer than any one Git command holds the index

os.environ.setdefault("GIT_OPTIONAL_LOCKS", "0")  # a command that only reads never takes the index lock

BOARD = "refs/heads/p8-board"      # the board is a branch, so any clone and any device can read it

REMOTE = "refs/remotes/origin/p8-board"

limit_http()                      # every process the tool starts inherits it, as it does the PATH

GONE: list[str] = []              # what Git said when the connection to origin died, so one command waits for it once

# What Git has already answered in this process. A question that names its objects by full hash has one answer for
# good, and the address of the remote is asked once for each command. Where a ref points is never kept.
FIXED: dict[tuple[str, ...], Done] = {}

HASHED = re.compile(r"[0-9a-f]{40}(\.\.[0-9a-f]{40})?([:^].*)?")

def lasting(a: tuple[str, ...]) -> bool:
    """Whether the answer to one Git command may be kept, or must be asked again every time."""
    named = [x for x in a[1:] if not x.startswith("-")]
    if a[0] in ("log", "rev-list", "merge-base", "cat-file", "diff-tree", "rev-parse", "ls-tree") and named:
        if all(HASHED.fullmatch(x) for x in (named[:1] if a[0] == "ls-tree" else named)):
            return True
    return a[:2] == ("remote", "get-url")

def asked(a: tuple[str, ...], inp: str | None, env: dict[str, str] | None) -> Done:
    """One start of Git. It lets one process at a time write the index, so a command that finds it locked by another
    agent's waits and tries again."""
    for _ in range(LOCK_TRIES):
        r = subprocess.run(["git", *a], cwd=ROOT, input=inp, capture_output=True, text=True, env=env)
        if not (r.returncode and "index.lock" in r.stderr):
            break
        time.sleep(0.1)
    return r

def ssh_limits() -> dict[str, str]:
    """What the environment of a Git command needs so that ssh gives up a silent host. Nothing when origin is not
    reached through ssh, or a person chose a program of their own for it."""
    url = origin_configured() or git("remote", "get-url", "origin", check=False).stdout.strip()
    if os.environ.get("GIT_SSH") or not over_ssh(url):
        return {}
    chosen = os.environ.get("GIT_SSH_COMMAND") or asked(("config", "core.sshCommand"), None, None).stdout
    command = ssh_with_limit(chosen)
    return {"GIT_SSH_COMMAND": command} if command else {}

def guard_cannot_refuse(a: tuple[str, ...]) -> bool:
    """Whether a push may leave out the push hook: the hook is p8's guard, which refuses nothing but a push to the
    trunk, and the push writes only the tool's own channels. A hook of anyone else's always runs, since what it guards
    is unknown, and so does the guard on any other push."""
    if a[0] != "push" or not channels_only(a):
        return False
    try:
        with open(HOOK) as f:
            return f.read() == GUARD % ENTRY
    except OSError:
        return False

def origin_configured() -> str | None:
    """The address the repository's config file gives origin, read with no start of Git. None is not an answer, since
    a remote can come from another file: the caller asks Git then."""
    try:
        with open(CONFIG) as f:
            return origin_in(f.read())
    except (OSError, UnicodeDecodeError):
        return None

def reached(a: tuple[str, ...]) -> Done:
    """One Git command that talks to origin, started with no housekeeping after it and no hook that cannot apply.
    Where the connection dies it is given up, and whatever else this command of the tool would ask origin is answered
    as not reached at once. The next command tries again."""
    if GONE:
        return Done(a, 128, "", GONE[0])
    own = OWN + ((a[0], "--no-verify") + a[1:] if guard_cannot_refuse(a) else a)
    r = asked(own, None, {**os.environ, **ssh_limits()})
    if r.returncode and DEAD.search(r.stderr):
        GONE.append(r.stderr)
    return r

def answered(a: tuple[str, ...], inp: str) -> Done:
    """The answer to one question that Git is asked as it stands: one it gave before, one the reader gives, or a start
    of Git. A blob to keep is written here."""
    if (*a, inp) in FIXED:
        return FIXED[(*a, inp)]
    if a == ("hash-object", "-w", "--stdin"):
        return Done(a, 0, OBJECTS.write("blob", inp.encode()) + "\n", "")
    if a[0] in NETWORK:
        return reached(a)
    head = OBJECTS.read("HEAD") if keepable(a) and not inp else None
    if head:
        return kept(P8DIR, ROOT, head[0], a, lambda: asked(a, inp, None))
    known = told(OBJECTS, a)
    r = Done(a, *known, "") if known else asked(a, inp, None)
    if lasting(a) and (r.returncode == 0 or a[0] == "remote"):
        FIXED[(*a, inp)] = r
    return r

def git(*a: str, inp: str | None = None, check: bool = True, env: dict[str, str] | None = None) -> Done:
    """One git command run in the project root. The tool stops if it fails, unless check is False. A command given an
    environment, so an index or an author of its own, is a start of Git, except a commit written as an author."""
    written = made(OBJECTS, a, env) if env is not None and not inp else None
    r = answered(a, inp or "") if env is None else Done(a, *written, "") if written else asked(a, inp, env)
    if check and r.returncode:
        sys.exit("p8: git %s failed: %s" % (" ".join(a), r.stderr.strip()))
    return r

def schematic() -> Json:
    """The schematic of the project, read from .p8/schematic.json."""
    with open(os.path.join(ROOT, ".p8", "schematic.json")) as f:
        return json.load(f)

PKG: str = schematic()["package"]

PROJECT: str = schematic().get("name", os.path.basename(ROOT))

FORMER: list[str] = schematic().get("moved_from", [])

def local(path: str) -> str | None:
    """A path as Git reports it, made relative to the project. None if it lies outside the project."""
    if path.startswith(PREFIX):
        return path[len(PREFIX):]
    for old in FORMER:  # where the project lived earlier in this repository's history
        if path.startswith(old):
            return path[len(old):]
    return None

# The subject of each commit is a plain sentence. The body is the event as JSON.
def tip(ref: str = BOARD) -> str | None:
    """The commit a ref points at, or None if there is no such ref."""
    r = git("rev-parse", "-q", "--verify", ref, check=False)
    return r.stdout.strip() if r.returncode == 0 else None

def commit_at(ref: str) -> str:
    """The commit a ref points at. The tool stops if there is none."""
    return git("rev-parse", "-q", "--verify", ref + "^{commit}").stdout.strip()

def line_from(old: str, new: str) -> list[str] | None:
    """The messages of the commits after old up to new, oldest first, when they are a short line of single parents, as
    the board is between two events. None when they are not, and then Git has to say how the two stand."""
    said: list[str] = []
    at = tip(new + "^{commit}")
    while at != old:
        found = OBJECTS.read(at) if at else None
        head, _, message = (found[2] if found else b"").decode(errors="replace").partition("\n\n")
        parents = [l[7:] for l in head.splitlines() if l.startswith("parent ")]
        if len(parents) != 1 or len(said) == SHORT:
            return None
        said.append(message)
        at = parents[0]
    return said[::-1]

def is_ancestor(old: str, new: str) -> bool:
    """Whether one commit is in the history of another."""
    if HASHED.fullmatch(old) and line_from(old, new) is not None:
        return True
    return git("merge-base", "--is-ancestor", old, new, check=False).returncode == 0

def blob_at(commit: str | None, path: str) -> str | None:
    """The blob a path holds at a commit, or None."""
    if not commit:
        return None
    r = git("rev-parse", "-q", "--verify", "%s:%s" % (commit, path), check=False)
    return r.stdout.strip() if r.returncode == 0 else None

def identity(who: str, mail: str | None = None, when: str | None = None) -> dict[str, str]:
    """The environment in which Git writes a commit as this author and committer, at this time if one is given."""
    mail = mail or who + "@p8.local"
    env = dict(os.environ, GIT_AUTHOR_NAME=who, GIT_AUTHOR_EMAIL=mail, GIT_COMMITTER_NAME=who, GIT_COMMITTER_EMAIL=mail)
    if when:
        env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = when + " +0000"
    return env

def identity_of(commit: str) -> dict[str, str]:
    """The identity and the time a commit was written with, so a copy of it reads the same."""
    who, mail, when = git("log", "-1", "--format=%an|%ae|%at", commit).stdout.strip().split("|")
    return identity(who, mail, when)

def new_tree(base: str | None, files: dict[str, str | None]) -> str:
    """The tree of base with these files changed, a file whose blob is None taken out. No index takes part, and no
    file of the folder."""
    return OBJECTS.changed(tree_of(base) if base else None, files)

def new_commit(parent: str | None, files: dict[str, str | None], message: str, who: str = "p8", when: int | None = None) -> str:
    """Make a commit on top of parent with these files changed. Touches no working file and no shared index."""
    args = ["commit-tree", new_tree(parent, files), "-m", message] + (["-p", parent] if parent else [])
    return git(*args, env=identity(who, when=str(when) if when else None)).stdout.strip()

def tree_of(commit: str) -> str:
    """The tree of a commit."""
    return git("rev-parse", "-q", "--verify", commit + "^{tree}").stdout.strip()
