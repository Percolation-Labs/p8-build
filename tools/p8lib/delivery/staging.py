"""The core's cheap gating stages, owed by a push of a repository that holds the core, as p8 itself does.

The stories prove the tool; p8b's own stages prove the rest of what the trunk build gates on: p8b check judges the
schematic against the code, and the core scenarios run scripted agents against the real p8 and p8b. A push runs
both on a clean copy of exactly the delivered commit, with the p8b built from its own core, so a stage that would
turn main red never reaches a pull request. The test stage is the stories, which the push already owes by surface,
and the slow stages stay with the trunk build. A pass is kept by the content of core/, tools/ and .p8/, so the same
content is never staged twice.
"""
from __future__ import annotations

import hashlib, os, subprocess, sys, tempfile, time

from p8lib.gitio import P8DIR, git
from p8lib.delivery.core import BUILT, CORE, built

STAGES = (["check"], ["scenarios", "--set", "core"])  # p8b's gating stages a push can afford; test is the stories
STAGED = ("core", "tools", ".p8")  # what the stages read
KEPT = os.path.join(P8DIR, "staged")  # one file for each content whose stages passed here

def staged_key(commit: str) -> str | None:
    """The content the stages judge, as one key over the Git objects they read. None when the commit holds no core."""
    if git("cat-file", "-e", "%s:%s" % (commit, CORE), check=False).returncode:
        return None
    objects = [git("rev-parse", "-q", "--verify", "%s:%s" % (commit, p), check=False).stdout.strip() for p in STAGED]
    return hashlib.sha256(" ".join(objects).encode()).hexdigest()

def run_stages(commit: str) -> tuple[bool, str]:
    """Run each stage on a clean copy of the commit with its own p8b. Whether all passed, and what the first that
    failed said, or the stages' lines."""
    work = tempfile.mkdtemp(prefix="p8-stages-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, commit)
    try:
        why, _ = built(work, commit)
        if why:
            return False, why
        lines = []
        for stage in STAGES:
            r = subprocess.run([os.path.join(work, CORE, BUILT), *stage, "--project", work], cwd=work, capture_output=True, text=True,
                               env=dict(os.environ, P8_OFFLINE="1"))
            lines += [l for l in r.stdout.splitlines() if l.startswith(stage[0] + " ") or l.startswith("    ")]
            if r.returncode:
                return False, "\n".join(lines) or (r.stdout + r.stderr).strip()
        return True, "\n".join(lines)
    finally:
        git("worktree", "remove", "--force", work, check=False)

def staged(commit: str) -> None:
    """Refuse a delivery whose core stages fail on it. A pass on the same content stands."""
    key = staged_key(commit)
    if key is None:
        return
    if os.path.exists(os.path.join(KEPT, key)):
        print("p8b check and the core scenarios passed before on the same content")
        return
    t0 = time.time()
    ok, said = run_stages(commit)
    print(said)
    if not ok:
        sys.exit("p8: a gating stage of p8b fails on the delivered work, so the trunk build would be red. Nothing was delivered.")
    os.makedirs(KEPT, exist_ok=True)
    with open(os.path.join(KEPT, key), "w") as f:
        f.write("passed\n")
    print("p8b check and the core scenarios pass, in %.0fs; the full suite and the slow stages run on the trunk build" % (time.time() - t0))
