"""The cheap judgements: what can fail without a build, answered in milliseconds before anything expensive starts.

A cap, a boundary, a file over its size and a function too long are read from the files themselves. Judging them
costs one run of the schematic check in the folder that is already there, so none of them is worth a clean copy,
a checkout or a test run. [PHIL-22]
"""
from __future__ import annotations

import os, subprocess, sys

from p8lib.gitio import ENTRY, PREFIX, ROOT, SEAT, TOP, git, local

TOOL_FIRST = ("p8: the schematic check fails on this work, so this is not verified. It was judged in the folder as it "
              "stands, before anything expensive ran: no clean copy was built, no checkout was made and no test was run.")

def tool_is_committed() -> bool:
    """Whether the tool in the folder is the tool that is committed. A tool kept in the repository can itself be an
    agent's finished but uncommitted work, and such a tool judges no other agent's commit: that is the clean copy's
    own tool's job, also where ./p8 runs the trunk's copy, since the commit may change how it is judged. A tool installed outside the repository is nobody's work in progress."""
    tools = os.path.dirname(os.path.realpath(SEAT))
    if not tools.startswith(TOP + os.sep):
        return True
    rel = os.path.relpath(tools, TOP).replace(os.sep, "/")
    return not git("diff", "--name-only", "HEAD", "--", ":(top)" + rel).stdout.strip()

def committed_paths(head: str) -> list[str]:
    """The files one commit changed, as paths from the project root."""
    out = git("diff-tree", "-r", "--root", "--no-commit-id", "--name-only", head).stdout.splitlines()
    return [p for p in (local(f) for f in out) if p]

def as_committed(head: str, paths: list[str]) -> list[str]:
    """The paths the folder holds exactly as the commit holds them. A judgement on such a file in the folder is a
    judgement on the commit; one that differs is left to the clean copy, which reads the commit itself."""
    if not paths:
        return []
    moved = {local(f) for f in git("diff", "--name-only", head, "--", *(PREFIX + p for p in paths)).stdout.splitlines()}
    return [p for p in paths if p not in moved and os.path.isfile(os.path.join(ROOT, p))]

def about(line: str, paths: list[str]) -> bool:
    """Whether a finding of the check is about one of these files. A finding opens with the file or files it names."""
    named = line.split(": ", 1)[0].split(", ")
    return any(p == n or n.startswith(p + ":") for p in paths for n in named)

def findings_about(paths: list[str]) -> list[str]:
    """What the schematic check says about these files, read from the folder in milliseconds. This is the one
    mechanism, asked once by each command at its own cheapest point: p8 commit asks about the files it is about to
    take, before it writes anything, and p8 verify about the files a commit holds, before it builds a clean copy.
    Empty when there is nothing to answer cheaply, which is also the answer when the tool in the folder is not the
    committed one: such a tool judges nobody's commit, that being the clean copy's own tool's job."""
    if not paths or not tool_is_committed():
        return []
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
    r = subprocess.run([sys.executable, "-B", ENTRY, "check"], cwd=ROOT, capture_output=True, text=True, env=env)
    if not r.returncode:
        return []
    return [l for l in r.stdout.splitlines() if about(l, paths)]

def cheap_findings(head: str) -> list[str]:
    """What the check says about one commit's own files: the files it changed, less any the folder no longer holds
    as the commit holds them, which only the clean copy can judge."""
    return findings_about(as_committed(head, committed_paths(head)))
