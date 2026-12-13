"""The packed release's acceptance, owed by a delivery of a repository that ships a release, as p8 itself does.

The stories run the tool from the repository, where it finds what only the repository has. A user runs the tool
installed from the packed release, so a delivery is proven the way a user gets it: the delivered commit is packed
(core/ci/release.sh pack, then sums) and installed by core/ci/acceptance.sh in a fresh prefix, and every item must
pass. It costs about two minutes of processor time, so a pass is kept by the content that was packed and is never
run again on the same content.
"""
from __future__ import annotations

import hashlib, os, subprocess, sys, tempfile

from p8lib.gitio import P8DIR, git
from p8lib.delivery.core import built, cpu

ACCEPTANCE = "core/ci/acceptance.sh"   # a commit that holds it ships a release, and owes its acceptance
PACKED = ("core", "tools", "skills", ".p8/contracts/philosophy.md", "VERSION")  # what release.sh packs, and what p8b is built from
KEPT = os.path.join(P8DIR, "accepted")  # one file for each packed content whose acceptance passed here

def packed_key(commit: str) -> str | None:
    """The content the release of a commit is packed from, as one key over the Git objects of what is packed. None
    when the commit ships no release, which owes no acceptance."""
    if git("cat-file", "-e", "%s:%s" % (commit, ACCEPTANCE), check=False).returncode:
        return None
    objects = [git("rev-parse", "-q", "--verify", "%s:%s" % (commit, p), check=False).stdout.strip() for p in PACKED]
    return hashlib.sha256(" ".join(objects).encode()).hexdigest()

def carried_out(commit: str) -> tuple[bool, str, float]:
    """Pack the commit in a clean copy of exactly itself, with p8b built from its own core, and carry out the
    acceptance against that package. Whether every item passed, what it printed, and the processor seconds it took."""
    work = tempfile.mkdtemp(prefix="p8-release-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, commit)
    began, dist = cpu(), os.path.join(work, "dist")
    try:
        why, _ = built(work, commit)
        if why:
            return False, why, round(cpu() - began, 2)
        said = ""
        for step in (["sh", "core/ci/release.sh", "pack", dist], ["sh", "core/ci/release.sh", "sums", dist], ["bash", ACCEPTANCE, dist]):
            r = subprocess.run(step, cwd=work, capture_output=True, text=True)
            said += r.stdout + r.stderr
            if r.returncode:
                return False, said, round(cpu() - began, 2)
        return True, said, round(cpu() - began, 2)
    finally:
        git("worktree", "remove", "--force", work, check=False)

def lines(said: str) -> list[str]:
    """The items and the verdict of an acceptance, without the costs under each item."""
    return [s for s in said.splitlines() if s.startswith(("PASS ", "FAIL ", "acceptance:", "release:", "p8:"))]

def release_accepted(commit: str) -> None:
    """Refuse a delivery whose packed release fails its acceptance. A pass on the same packed content stands."""
    key = packed_key(commit)
    if key is None:
        return
    kept = os.path.join(KEPT, key)
    if os.path.exists(kept):
        with open(kept) as f:
            print("the packed release's acceptance passed before on the same content: %s" % f.read().strip())
        return
    print("carrying out the packed release's acceptance (release.sh pack and sums, then acceptance.sh), about 2 minutes")
    ok, said, secs = carried_out(commit)
    told = lines(said) or said.strip().splitlines()[-15:]
    if not ok:
        print("\n".join(told))
        sys.exit("p8: the packed release's acceptance fails on the delivered work, so it is not what a user would install. "
                 "Nothing was delivered.")
    verdict = (told or ["acceptance passed"])[-1].split(" against ")[0]  # the package's folder is gone
    os.makedirs(KEPT, exist_ok=True)
    with open(kept + ".new", "w") as f:
        f.write(verdict + "\n")
    os.replace(kept + ".new", kept)
    print("%s, in %.0fs of processor time; not run again on the same packed content" % (verdict, secs))
