"""Resolving: the way through a local commit that the trunk disagrees with, or that fails its verification there.

A follow that meets one lays it out on the trunk in a checkout of its own, with both versions between conflict marks.
An agent edits it there and follows again. What it left is the commit as it lands, under the author, the time and the
message it had, and it is verified like any replay before main moves. A replay that meets no conflict and fails its
verification is laid out the same way, at its last commit, where everything that was replayed is. Nothing is locked meanwhile: the shared folder,
main and the board are as they were, and what is being resolved is written in this clone only."""
from __future__ import annotations

import json, os, subprocess, sys
from dataclasses import asdict, dataclass, replace
from typing import NoReturn

from p8lib.gitio import Args, P8DIR, commit_at, git, identity_of, now, tree_of

PLACE = os.path.join(P8DIR, "resolve")

UNDECIDED = ".p8-undecided"        # names the files whose disagreement Git cannot mark, such as one changed here and removed there

@dataclass(frozen=True)
class Space:
    """One commit being resolved. onto is the commit it is laid out on, done the commit the resolution made, or None
    while it is open. failed is the tree that failed its verification, where the commit met no conflict."""
    commit: str
    agent: str | None
    at: float
    onto: str
    paths: list[str]
    done: str | None = None
    failed: str = ""

def folder(commit: str) -> str:
    """The checkout a commit is resolved in."""
    return os.path.join(PLACE, commit[:12])

def space_of(commit: str) -> Space | None:
    """What this clone has written down about resolving a commit."""
    if not os.path.exists(folder(commit) + ".json"):
        return None
    with open(folder(commit) + ".json") as f:
        return Space(**json.load(f))

def keep(s: Space) -> Space:
    """Write a space down, whole or not at all."""
    os.makedirs(PLACE, exist_ok=True)
    with open(folder(s.commit) + ".new", "w") as f:
        json.dump(asdict(s), f, indent=1)
    os.replace(folder(s.commit) + ".new", folder(s.commit) + ".json")
    return s

def inside(s: Space, *args: str, check: bool = True) -> str:
    """What one Git command printed in the checkout of a space. Its index is its own, so the shared one never moves."""
    r = subprocess.run(["git", "-c", "core.quotePath=false", *args], cwd=folder(s.commit), capture_output=True, text=True)
    if check and r.returncode:
        sys.exit("p8: nothing was moved. git %s failed in %s: %s" % (" ".join(args), folder(s.commit), r.stderr.strip()))
    return r.stdout

def kept(commit: str) -> str:
    """Keep a commit under a local ref of its own, which no p8 removes, and answer the ref."""
    ref = "refs/p8/kept/" + commit[:12]
    git("update-ref", ref, commit)
    return ref

def made_of(s: Space) -> str:
    """The commit of what the checkout holds now: every file Git knows there, under the author, the time and the
    message of the commit that is resolved. The checkout then stands on it, so Git never clears it away."""
    inside(s, "add", "-u")
    message = git("log", "-1", "--format=%B", s.commit).stdout.rstrip("\n")
    new = git("commit-tree", inside(s, "write-tree").strip(), "-p", s.onto, "-m", message, env=identity_of(s.commit)).stdout.strip()
    inside(s, "update-ref", "--no-deref", "HEAD", new)
    return new

def left(s: Space) -> list[str]:
    """The files of a space that are not resolved yet."""
    marked = inside(s, "grep", "-lE", "^(<{7}|>{7}) [0-9a-f]{40}", check=False).splitlines()  # exit 1 is none
    note = os.path.join(folder(s.commit), UNDECIDED)
    return marked + ([UNDECIDED] if os.path.exists(note) else [])

def quiet(s: Space) -> int:
    """The minutes since anything was done in a space: it was laid out, or a file of it was written."""
    full = [os.path.join(folder(s.commit), p) for p in s.paths + inside(s, "diff", "--name-only").splitlines()]
    return int((now() - max([s.at] + [os.path.getmtime(p) for p in full if os.path.isfile(p)])) / 60)

def lay(s: Space, tree: str) -> None:
    """Lay a commit out on the trunk for an agent to resolve, in the checkout that stands there or a new one."""
    if os.path.exists(os.path.join(folder(s.commit), ".git")):
        inside(s, "checkout", "-q", "-f", "--detach", s.onto)
    else:
        git("worktree", "prune")
        git("worktree", "add", "-q", "--detach", folder(s.commit), s.onto)
    inside(s, "read-tree", "--reset", "-u", tree)
    silent = [p for p in s.paths if p not in left(s)]
    if silent:
        with open(os.path.join(folder(s.commit), UNDECIDED), "w") as f:
            f.write("Git could put no conflict marks in these files. Leave each as it should be, or delete it, then delete this file:\n%s\n" % "\n".join(silent))
    keep(s)

def how(s: Space, files: list[str]) -> NoReturn:
    """Stop the follow, and say where the disagreement is settled and the one command that goes on from there."""
    subject = git("log", "-1", "--format=%s", s.commit).stdout.strip()
    print("the commit is %s: %s\nit is laid out as it would land on the trunk in %s\nto resolve there: %s\n"
          "one side is git show %s, the other git show %s:<path>. The edited files keep the commit's author and message. A new file is taken once you git add it there."
          % (s.commit[:8], subject, folder(s.commit), ", ".join(files), s.commit[:8], s.onto[:8]))
    sys.exit("p8: nothing was moved. The local commit %s and main on origin both changed %s. Two finished files disagree. Resolve them "
             "in %s, then: p8 follow --agent %s" % (s.commit[:8], ", ".join(s.paths), folder(s.commit), s.agent or "<you>"))

def busy(s: Space, me: str | None) -> bool:
    """Whether another agent works in a space: it is theirs, and not left alone for as long as a lease stands."""
    from p8lib.claim.holding import lease_term  # asked here: p8lib.claim imports this module's package
    return s.agent not in (None, me) and (not me or quiet(s) <= lease_term())

def wait_for(s: Space, me: str | None) -> Space:
    """The space, in the hands of whoever asks. While another agent works in it, the asker is told who, and what goes
    on meanwhile. One left alone for as long as a lease stands passes to the next who asks, with what was done in it."""
    from p8lib.claim.holding import lease_term  # asked here, as in busy
    if s.agent in (None, me):
        return keep(replace(s, agent=me))
    minutes = quiet(s)
    if busy(s, me):
        why = "disagrees with main on origin in " + ", ".join(s.paths) if s.paths else "fails its verification on top of main on origin"
        sys.exit("p8: nothing was moved, and nothing is broken. %s is resolving the local commit %s, which "
                 "%s, and last worked on it %d minutes ago. Until then only a file that the trunk changed cannot be opened: open, put and "
                 "commit every other file as before. It passes to you after %d quiet minutes: p8 follow --agent %s"
                 % (s.agent, s.commit[:8], why, minutes, lease_term(), me or "<you>"))
    print("%s left this resolution %d minutes ago, so it is yours now, with what was done in it." % (s.agent, minutes))
    return keep(replace(s, agent=me, at=now()))

def laid(s: Space, tree: str) -> None:
    """Lay a commit out, after what stood in its checkout before is kept and that is said."""
    before = space_of(s.commit)
    if before:
        print("the commit is laid out anew, because the trunk moved again. What stood there is kept at %s." % kept(made_of(before)))
    lay(s, tree)

def disputed(commit: str, onto: str, tree: str, paths: list[str], a: Args) -> str:
    """The resolution of a commit that disagrees with the trunk, once its agent has finished one. Otherwise the follow
    ends here: a space is laid out, or the one that stands is named with what is left to do in it."""
    s = space_of(commit)
    if s is None or s.done:
        s = Space(commit, a.agent or (s.agent if s else None), now(), onto, paths)
        laid(s, tree)
        how(s, left(s))
    s = wait_for(s, a.agent)
    todo = left(s)
    if todo:
        how(s, todo)
    return str(keep(replace(s, done=made_of(s))).done)

def form_of(commit: str, me: str | None) -> str:
    """The form a commit is replayed in: its resolution when it has one, with what its agent changed there since.
    A space whose replay failed its verification has nothing left to mark, so it is finished when its agent follows."""
    s = space_of(commit)
    if s and s.failed and not s.done and not busy(s, me):
        s = wait_for(s, me)
        s = keep(replace(s, done=made_of(s)))
    if s is None or s.done is None:
        return commit
    if s.agent == me and not left(s) and inside(s, "diff", "--name-only"):
        s = keep(replace(s, done=made_of(s)))
    return str(s.done)

def fixing(later: list[str]) -> list[Space]:
    """The open spaces among these commits whose replay failed its verification."""
    return [s for s in map(space_of, later) if s and s.failed and not s.done]

def failed_before(later: list[str], head: str, me: str | None) -> None:
    """Stop the follow of an agent whose replay is what failed already, while another agent fixes it. Anything else,
    because the trunk or the local work moved since, is verified: it may pass, and then nobody waits."""
    for s in fixing(later):
        if s.failed == tree_of(head):
            wait_for(s, me)

def reopened(spaces: list[Space], agent: str | None, tree: str) -> str:
    """Open finished spaces again for one agent, when the tree they led to failed, and name those of a conflict."""
    for s in spaces:
        keep(replace(s, done=None, agent=agent or s.agent, at=now(), failed=tree if s.failed else ""))
    places = [folder(s.commit) for s in spaces if not s.failed]
    return "The resolution is open again in %s. " % ", ".join(places) if places else ""

def failing(later: list[str], made: list[str], me: str | None) -> str:
    """What to do about replayed content that failed its verification. Each resolution in it is open again, and the
    last commit is laid out, since its checkout holds all that was replayed. One agent has them all, so no two wait for
    each other: the one who works on it already, or else the one who met the failure."""
    tree, last = tree_of(made[-1]), later[-1]
    again = [s for s in map(space_of, later) if s and s.done]
    for s in fixing(later):
        if busy(s, me):
            reopened(again, s.agent, tree)
            wait_for(keep(replace(s, failed=tree)), me)
    said = reopened(again, me, tree)
    if last not in [s.commit for s in again]:
        laid(Space(last, me, now(), commit_at(made[-1] + "^"), [], failed=tree), tree)
    return said + "All that was replayed is laid out in %s, and what you change there lands in the local commit %s. Fix it, then: p8 follow --agent %s" % (
        folder(last), last[:8], me or "<you>")

def cleared() -> None:
    """Give up every space once main has followed. One that was still open is kept first, and that is said."""
    for name in sorted(os.listdir(PLACE)) if os.path.isdir(PLACE) else []:
        s = space_of(name[:-5]) if name.endswith(".json") else None
        if s is None:
            continue
        if s.done is None:
            print("the resolution of %s by %s is not needed any more. What was done in it is kept at %s."
                  % (s.commit[:8], s.agent or "an agent", kept(made_of(s))))
        git("worktree", "remove", "--force", folder(s.commit), check=False)
        os.unlink(folder(s.commit) + ".json")
