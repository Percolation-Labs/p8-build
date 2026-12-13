"""The install smoke, owed by a delivery of a repository that ships a release, as p8 itself does.

The stories run the tool from the repository, where it finds what only the repository has. A user runs the tool
installed from the packed release, so a push proves the way a user gets it, quickly: the delivered commit is packed
in a clean copy of exactly itself and core/ci/smoke.sh installs it in a fresh prefix, inits a project, claims a card
and says a message on every python3 from 3.10 the machine has (release.sh try <out> smoke). It costs seconds. The
full packed acceptance (core/ci/acceptance.sh, minutes) runs on the trunk build and before a release, not here. A
pass is kept by the content that was packed and is never run again on the same content.
"""
from __future__ import annotations

import hashlib, os, subprocess, sys, tempfile, time

from p8lib.gitio import P8DIR, git
from p8lib.delivery.core import built, cpu

RELEASED = "core/ci/acceptance.sh"   # a commit that holds it ships a release, and owes the smoke
PACKED = ("core", "tools", "skills", ".p8/contracts/philosophy.md", "VERSION")  # what release.sh packs, and what p8b is built from
KEPT = os.path.join(P8DIR, "smoked")  # one file for each packed content whose smoke passed here

def packed_key(commit: str) -> str | None:
    """The content the release of a commit is packed from, as one key over the Git objects of what is packed. None
    when the commit ships no release, which owes no smoke."""
    if git("cat-file", "-e", "%s:%s" % (commit, RELEASED), check=False).returncode:
        return None
    objects = [git("rev-parse", "-q", "--verify", "%s:%s" % (commit, p), check=False).stdout.strip() for p in PACKED]
    return hashlib.sha256(" ".join(objects).encode()).hexdigest()

def carried_out(commit: str) -> tuple[bool, str, float]:
    """Pack the commit in a clean copy of exactly itself, with p8b built from its own core, and carry out the smoke
    against that package. Whether every step passed, what it printed, and the processor seconds it took."""
    work = tempfile.mkdtemp(prefix="p8-smoke-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, commit)
    began = cpu()
    try:
        why, _ = built(work, commit)
        if why:
            return False, why, round(cpu() - began, 2)
        r = subprocess.run(["sh", "core/ci/release.sh", "try", os.path.join(work, "dist"), "smoke"], cwd=work, capture_output=True, text=True)
        return r.returncode == 0, r.stdout + r.stderr, round(cpu() - began, 2)
    finally:
        git("worktree", "remove", "--force", work, check=False)

def smoked(commit: str) -> None:
    """Refuse a delivery whose packed release fails the install smoke. A pass on the same packed content stands."""
    key = packed_key(commit)
    if key is None:
        return
    kept = os.path.join(KEPT, key)
    if os.path.exists(kept):
        print("the install smoke passed before on the same packed content")
        return
    t0 = time.time()
    ok, said, secs = carried_out(commit)
    told = [s for s in said.splitlines() if s.startswith(("PASS ", "FAIL ", "smoke:", "release:"))] or said.strip().splitlines()[-15:]
    if not ok:
        print("\n".join(told))
        sys.exit("p8: the packed release fails the install smoke, so it is not what a user would install. Nothing was delivered.")
    os.makedirs(KEPT, exist_ok=True)
    with open(kept, "w") as f:
        f.write("passed\n")
    print("%s, in %.0fs (%.0fs of processor time); the full packed acceptance runs on the trunk build" % (told[-1], time.time() - t0, secs))
