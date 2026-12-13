"""The core in a clean copy: the stories run the p8b a user runs, built from the copy's own core.

A clean checkout holds no build, and the tool asks p8b for leases only when one is built beside it, so without this
a clean copy proves the Python path alone while every user with a built core runs the other one. The copy is given
p8b built from its own core/. A build is kept in the Git folder under the tree of core/ it was built from, so a
core that did not change costs a copy and no build. A core that does not build fails verification.
"""
from __future__ import annotations

import os, shutil, subprocess

from p8lib.gitio import P8DIR, git

CORE = "core"                                         # the core's folder, from the top of the repository
BUILT = os.path.join("_build", "install", "default", "bin", "p8b")  # where dune puts p8b, under the core, and where the tool looks
KEPT = os.path.join(P8DIR, "core")                    # one p8b for each tree of core/ built here

def cpu() -> float:
    """The processor seconds the programs this process started have used so far."""
    t = os.times()
    return t.children_user + t.children_system

def built(work: str, head: str) -> tuple[str | None, float]:
    """Put p8b built from the commit's own core into a clean copy at work. Says why it could not, or None, with the
    processor seconds a build took. A commit that holds no core has nothing to build and nothing is put."""
    tree = git("rev-parse", "-q", "--verify", "%s:%s" % (head, CORE), check=False).stdout.strip()
    if not tree:
        return None, 0.0
    kept, began = os.path.join(KEPT, tree, "p8b"), cpu()
    if not os.path.exists(kept):
        why = build(os.path.join(work, CORE), kept)
        if why:
            return why, round(cpu() - began, 2)
    place = os.path.join(work, CORE, BUILT)
    os.makedirs(os.path.dirname(place), exist_ok=True)
    shutil.copy2(kept, place)
    return None, round(cpu() - began, 2)

def build(core: str, kept: str) -> str | None:
    """Build p8b with dune in a copy's core and keep it. Says why it failed, or None."""
    try:
        r = subprocess.run(["dune", "build", "--root", core, "@install"], capture_output=True, text=True)
    except FileNotFoundError:
        return "p8: dune is not here, so the core of the committed work cannot be built and the stories cannot run with it"
    if r.returncode or not os.path.exists(os.path.join(core, BUILT)):
        tail = "\n".join((r.stderr.strip() or r.stdout.strip()).splitlines()[-15:])
        return "p8: the core of the committed work does not build, so this is not verified\n" + tail
    os.makedirs(os.path.dirname(kept), exist_ok=True)
    shutil.copy2(os.path.join(core, BUILT), kept + ".new")
    os.replace(kept + ".new", kept)
    return None
