"""What the host says became of the acceptance of a release, and whether it is tried again. Read by release-accept.sh.

On stdin stands the host's list of every job of one release run, of all its tries:
  GET /repos/<repo>/actions/runs/<id>/jobs?filter=all

  release_tries.py why <platform>     why that platform left no word, for example darwin-arm64
  release_tries.py again <allowed>    "try <job>: <words>", "try all: <words>" or "leave: <words>"

A job that was never given a runner has runner_id 0 and no steps, and the host calls it cancelled, which is also what
it calls a job that was stopped halfway. So the steps are asked, never the conclusion alone.
"""
from __future__ import annotations

import json, sys
from typing import Any

Job = dict[str, Any]
ACCEPTANCE = "Install the published package and carry out the acceptance"  # the step of p8-release.yml that tries a release
SYSTEMS = {"macos": "darwin", "ubuntu": "linux"}  # how a runner's label begins, and how `release.sh platform` does


def outcome(job: Job) -> str | None:
    """How the acceptance itself ended in a job, or None when it never began there."""
    found = [s.get("conclusion") for s in job.get("steps") or [] if s["name"] == ACCEPTANCE]
    return found[0] if found and found[0] != "skipped" else None


def accepts(jobs: list[Job]) -> list[Job]:
    return [j for j in jobs if j["name"].startswith("accept (")]


def latest(jobs: list[Job]) -> list[Job]:
    """The jobs of the last try. The host lists there what an earlier try finished, so it is the whole run."""
    last = max((j["run_attempt"] for j in jobs), default=0)
    return [j for j in jobs if j["run_attempt"] == last]


def why(jobs: list[Job], platform: str) -> str:
    """Why a platform left no word of its own."""
    if not jobs:
        return "its acceptance did not run, and the host does not say why"
    for job in accepts(latest(jobs)):
        if any(str(l).startswith(k) and platform.startswith(v + "-") for l in job["labels"] for k, v in SYSTEMS.items()):
            if outcome(job):
                return "its acceptance ran, and what it said was lost"
            if not job.get("runner_id") and job["conclusion"] == "cancelled":
                return "no runner was given, so nothing was tried and nothing failed"
    return "its acceptance did not run"


def again(jobs: list[Job], allowed: int) -> str:
    """Whether the run is tried again, and which job of it. A try is every attempt of the run, a person's included."""
    ran = [j["name"] for j in accepts(jobs) if outcome(j) not in (None, "success")]
    if ran:
        return "leave: the acceptance ran and did not pass in %s, and that is never tried again by itself" % ran[0]
    last = latest(jobs)
    waiting = [j for j in accepts(last) if j["conclusion"] != "success" and not outcome(j)]
    # What is tried again may only be the acceptance: a build or a publish that failed is a fault, and dear on macOS.
    broken = [j["name"] for j in last if j["conclusion"] != "success" and j not in waiting and j["name"] != "accepted"]
    if broken:
        return "leave: the job %s did not succeed, and another try of the acceptance does not mend that" % broken[0]
    if not waiting:
        return "leave: no acceptance is left to try"
    tries = last[0]["run_attempt"]
    if tries >= allowed:
        return "leave: it was tried %d times, and after %d only a person tries again, with the failed jobs of the run" % (tries, allowed)
    which = str(waiting[0]["id"]) if len(waiting) == 1 else "all"
    return "try %s: it is tried again by itself, after try %d of %d, unless a newer version comes first" % (which, tries, allowed)


if __name__ == "__main__":
    told: list[Job] = json.load(sys.stdin)["jobs"]
    print(why(told, sys.argv[2]) if sys.argv[1] == "why" else again(told, int(sys.argv[2])))
