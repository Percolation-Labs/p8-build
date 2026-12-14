"""Where the running tool lives: in a folder of its own that a person installed or checked out, or in the copy of the
trunk's tool that the launcher ./p8 keeps under <git dir>/p8/tool and tools/p8_trunk.py makes."""
from __future__ import annotations

import json, os, shutil

BUILDS = (os.path.join("core", "bin", "p8b"),  # where a release holds p8b, and where a checkout that built it does
          os.path.join("core", "_build", "install", "default", "bin", "p8b"))

def beside(entry: str) -> str:
    """The folder that holds tools/, skills/ and the rest of the tool this p8.py is the entry of."""
    return os.path.dirname(os.path.dirname(entry))

def is_copy(entry: str) -> bool:
    """Whether this p8.py is in a copy of the trunk's tool: such a copy says of which commit it was made."""
    return os.path.isfile(os.path.join(beside(entry), "MADE")) and os.path.basename(os.path.dirname(beside(entry))) == "tool"

def lasting(entry: str) -> str:
    """The path by which this tool is called again, in a push hook or by p8b. The copy that stands for the trunk is
    called by a small script that stays in place and runs the copy of the day, since a copy is taken away in time."""
    home, name = os.path.split(beside(entry))
    try:
        with open(os.path.join(home, "at")) as f:
            stands = is_copy(entry) and f.read().split()[1:] == [name]
    except OSError:
        stands = False
    return os.path.join(home, "p8.py") if stands else entry

def seat(entry: str, p8dir: str, top: str) -> str:
    """The place this tool's files have in the repository worked on: the shared folder's own tools/ for a copy of this
    repository's trunk, and where the tool stands for any other."""
    mine = is_copy(entry) and os.path.realpath(os.path.join(p8dir, "tool")) == os.path.realpath(os.path.dirname(beside(entry)))
    return os.path.join(top, "tools", "p8.py") if mine else entry

def shared_folder(gitdir: str) -> str:
    """The folder checked out for a Git folder: the one above it, or the one a linked worktree's Git folder names."""
    try:
        with open(os.path.join(gitdir, "gitdir")) as f:
            return os.path.dirname(f.read().strip())
    except OSError:
        return os.path.dirname(gitdir)

def installed(name: str) -> str | None:
    """A program of the release installed on this machine. An agent's PATH is often a short one, so it is also looked
    for where core/ci/install.sh puts it unless it is told another place."""
    return shutil.which(name) or shutil.which(os.path.expanduser("~/.local/bin/" + name))

def builds(entry: str) -> list[str]:
    """Where the p8b that goes with this tool can be, the best first: beside it. A copy has none beside it, so first
    the one a verification built from the same core and kept, then the one built in the shared folder."""
    if not is_copy(entry):
        return [os.path.join(beside(entry), b) for b in BUILDS]
    with open(os.path.join(beside(entry), "MADE")) as f:
        core = json.load(f)["same"].get("core")
    p8dir = os.path.dirname(os.path.dirname(beside(entry)))
    kept = [os.path.join(p8dir, "core", core, "p8b")] if core else []
    return kept + [os.path.join(shared_folder(os.path.dirname(p8dir)), b) for b in BUILDS]
