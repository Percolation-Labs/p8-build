"""The view of a card: its scratch files laid over everyone else's finished files, so any command runs on the whole."""
from __future__ import annotations

import os, shutil, subprocess, sys

from p8lib.gitio import Args, P8DIR, PREFIX, ROOT, commit_at, git
from p8lib.record import held_card
from p8lib.jurisdiction import changed_paths
from p8lib.delivery.landing import landing
from p8lib.delivery.scratch import ledger, space

def lay(src: str, dst: str) -> None:
    """Make one file of the view what its source is: a copy, or absent when the source is."""
    if os.path.lexists(dst):
        os.unlink(dst)
    if os.path.lexists(src):
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst, follow_symlinks=False)

def fresh_view(card: str) -> str:
    """A spare checkout of the last commit, with the shared folder's uncommitted finished files laid over it and the
    card's scratch files over those. It is a checkout and no trick of one language, so any tool runs in it."""
    work, head = os.path.join(P8DIR, "view", card), commit_at("HEAD")
    if os.path.exists(os.path.join(work, ".git")):
        for args in (("checkout", "-q", "-f", "--detach", head), ("clean", "-q", "-f", "-d")):
            subprocess.run(["git", *args], cwd=work, check=True, capture_output=True)
    else:
        git("worktree", "prune")
        git("worktree", "add", "-q", "--detach", work, head)
    root = os.path.join(work, PREFIX) if PREFIX else work
    for p in changed_paths():
        lay(os.path.join(ROOT, p), os.path.join(root, p))
    for p, o in ledger(card).items():
        if o.base or os.path.lexists(os.path.join(space(card), p)):  # a new file not written yet is not there
            lay(os.path.join(space(card), p), os.path.join(root, p))
    return root

def cmd_try(a: Args) -> None:
    """Run a command over the card's scratch files and everyone else's finished files, without putting anything.
    It is written after two dashes: p8 try <card> --agent <you> -- <command>. The command runs in a view outside the shared folder: the last commit, then the finished files others have put,
    then this card's scratch files. It ends as the command ends. With no command it prints where the view is."""
    held_card(a.card, a.agent)
    with landing(alone=False):  # never built from half of somebody's put
        root = fresh_view(a.card)
    command: list[str] = a.command
    if not command:
        print(root)
        return
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
    sys.exit(subprocess.run(command, cwd=root, env=env).returncode)
