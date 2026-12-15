"""What a put may not break: the files every agent's p8 reads or starts from the shared folder, whatever tool it runs.

p8 reads the project's own files under .p8 from the folder everyone shares, and in the project that holds the tool
it is started by the launcher there. So a put of one of these is first tried on the tool that runs now.
"""
from __future__ import annotations

import json, os, shutil, subprocess, sys, tempfile

from p8lib.gitio import Args, ENTRY, P8DIR, PREFIX, ROOT, TOP
from p8lib.record import event

LAUNCHER = "p8"
ASKS = (["settings"], ["who", ".p8/schematic.json"], ["status"])  # together they read every file of .p8 a command starts with

def last_words(r: subprocess.CompletedProcess[str]) -> str | None:
    """Why a command failed, in its last line, or None when it did not."""
    return None if r.returncode == 0 else (r.stderr.strip() or r.stdout.strip() or "status %d" % r.returncode).splitlines()[-1]

def project_fault(space: str, moving: list[str]) -> str | None:
    """Why the tool that runs now could not work on the project with these files put, or None. It is asked in an
    empty folder that holds nothing but .p8 as the put would leave it, with this repository's own board."""
    gitdir = os.path.dirname(P8DIR)
    with tempfile.TemporaryDirectory(prefix="p8-put-") as top:
        root = os.path.join(top, PREFIX)
        shutil.copytree(os.path.join(ROOT, ".p8"), os.path.join(root, ".p8"), ignore=shutil.ignore_patterns("book", "site"))
        for p in moving:
            there, mine = os.path.join(root, p), os.path.join(space, p)
            if os.path.isfile(mine):
                os.makedirs(os.path.dirname(there), exist_ok=True)
                shutil.copy2(mine, there)
            elif os.path.exists(there):
                os.unlink(there)
        env = dict(os.environ, GIT_DIR=gitdir, GIT_WORK_TREE=top, P8_NO_RECORD="1", P8_OFFLINE="1")
        for ask in ASKS:
            why = last_words(subprocess.run([sys.executable, ENTRY, *ask], cwd=root, env=env, capture_output=True, text=True))
            if why:
                return "p8 %s: %s" % (ask[0], why)
        with open(os.path.join(root, ".p8", "schematic.json"), encoding="utf-8") as f:  # no ask reads these, and every commit does
            return None if "modules" in json.load(f) else "It draws no modules."

def launcher_fault(space: str) -> str | None:
    """Why the launcher in a scratch space would not start p8 from the shared folder, or None. It runs in a folder
    with the shared folder's Git folder and tools, so it finds there what it would find in its place."""
    with tempfile.TemporaryDirectory(prefix="p8-put-") as top:
        for name in (".git", "tools"):
            os.symlink(os.path.join(TOP, name), os.path.join(top, name))
        shutil.copy2(os.path.join(space, LAUNCHER), os.path.join(top, LAUNCHER))
        env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
        try:
            return last_words(subprocess.run([os.path.join(top, LAUNCHER), "settings"], cwd=ROOT, env=env, capture_output=True, text=True))
        except OSError as e:
            return str(e)

def not_json(space: str, paths: list[str]) -> list[str]:
    """One line for each of these files that should hold JSON and does not."""
    out: list[str] = []
    for p in [p for p in paths if p.endswith(".json") and os.path.isfile(os.path.join(space, p))]:
        try:
            with open(os.path.join(space, p), encoding="utf-8") as f:
                json.load(f)
        except ValueError as e:
            out.append("%s: not JSON: %s" % (p, e))
    return out

def unreadable(space: str, moving: list[str]) -> list[str]:
    """One line for each kind of file in a put after which nobody's p8 would run, or nothing."""
    project = [p for p in moving if p.startswith(".p8/")]
    out = not_json(space, project)
    why = project_fault(space, project) if project and not out else None
    if why:
        out.append("%s: the p8 that runs here cannot read the project with it. %s" % (", ".join(project), why))
    if LAUNCHER in moving and holds_the_tool() and os.path.isfile(os.path.join(space, LAUNCHER)):
        why = launcher_fault(space)
        out += ["%s: this launcher does not start p8 here. %s" % (LAUNCHER, why)] if why else []
    return out

def holds_the_tool() -> bool:
    """Whether the repository worked on is the one that holds the tool."""
    return not PREFIX and os.path.isfile(os.path.join(TOP, "tools", "p8_trunk.py"))

def refuse_unreadable(a: Args, space: str, moving: list[str]) -> None:
    """Stop a put after which no agent's p8 would run in this folder."""
    lines = unreadable(space, moving)
    if lines:
        print("\n".join(lines))
        event("put_refused", agent=a.agent, card=a.card, why=lines)
        print("p8: nothing was put, because every agent's p8 here would fail. To change the form of a file p8 reads, first commit a "
              "tool that reads both forms, and change the file after.")
        sys.exit(4)
