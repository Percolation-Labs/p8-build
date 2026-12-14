# covers: ci
"""The story of a published release that nobody tried, because the host had no macOS runner free. The host's side is a
recorded answer: run-49394607039.json lists the jobs of the release run of 0.0.19, where the first try was given no
runner for macOS and the second ran there and failed. A stand-in for gh hands it out and notes what it is asked."""
import json, os, shutil, subprocess, sys

import pytest
from story_kit import ENV, P8, git

REPO = os.path.dirname(os.path.dirname(P8))
MAC = 152029823751  # the job of the first try that was given no runner
GH = """#!%s
import json, os, sys
here, args = os.path.dirname(os.path.abspath(__file__)), sys.argv[1:]
open(here + "/asked", "a").write(json.dumps(args) + "\\n")
if any("/workflows/" in a for a in args): print(open(here + "/run").read())
elif any("/jobs?" in a for a in args):
    if not os.path.exists(here + "/jobs"): sys.exit("gh: HTTP 503")
    print(open(here + "/jobs").read())
elif args[:2] == ["release", "view"]: print(open(here + "/notes").read() if os.path.exists(here + "/notes") else "Install: with brew.")
elif args[:2] == ["release", "edit"]: open(here + "/notes", "w").write(args[args.index("--notes") + 1])
""" % sys.executable


def recorded(tries: int) -> list[dict]:
    """The jobs the host listed once that many tries of the run were over."""
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "run-49394607039.json")) as f:
        return [j for j in json.load(f)["jobs"] if j["run_attempt"] <= tries]


class Release:
    """A repository at 0.0.19 with that version published on origin, and a host that answers what it is given."""

    def __init__(self, tmp: str) -> None:
        self.a, self.bin = os.path.join(tmp, "a"), os.path.join(tmp, "bin")
        os.makedirs(self.bin); os.makedirs(os.path.join(tmp, "verdicts"))
        shutil.copytree(os.path.join(REPO, "core", "ci"), os.path.join(self.a, "core", "ci"))
        shutil.copytree(os.path.join(REPO, "Formula"), os.path.join(self.a, "Formula"))
        git(tmp, "init", "-q", "--bare", "-b", "main", "origin.git"); git(self.a, "init", "-q", "-b", "main")
        git(self.a, "remote", "add", "origin", os.path.join(tmp, "origin.git"))
        self.version("0.0.19"); self.tag("v0.0.19")
        with open(os.path.join(self.bin, "gh"), "w") as f:
            f.write(GH)
        os.chmod(os.path.join(self.bin, "gh"), 0o755)
        self.host(recorded(1))

    def version(self, v: str) -> None:
        with open(os.path.join(self.a, "VERSION"), "w") as f:
            f.write(v + "\n")
        git(self.a, "add", "-A"); git(self.a, "commit", "-q", "-m", v); git(self.a, "push", "-q", "origin", "main")

    def tag(self, name: str) -> None:
        git(self.a, "tag", name); git(self.a, "push", "-q", "origin", "refs/tags/" + name)

    def host(self, jobs: "list[dict] | None", state: str = "completed failure") -> None:
        """What the host answers from now on. With no jobs it answers nothing when it is asked for them."""
        sha = subprocess.run(["git", "rev-parse", "v0.0.19"], cwd=self.a, capture_output=True, text=True).stdout.strip()
        with open(os.path.join(self.bin, "run"), "w") as f:
            f.write("49394607039 %s %s" % (state, sha))
        if os.path.exists(os.path.join(self.bin, "jobs")):
            os.remove(os.path.join(self.bin, "jobs"))
        if jobs is not None:
            with open(os.path.join(self.bin, "jobs"), "w") as f:
                json.dump({"jobs": jobs}, f)

    def run(self, *args: str) -> "tuple[int, str, list[list[str]]]":
        """release.sh as the runner calls it: how it ended, what it printed, and everything the host was asked."""
        asked = os.path.join(self.bin, "asked")
        open(asked, "w").close()
        env = dict(ENV, PATH=self.bin + os.pathsep + os.environ["PATH"], GITHUB_RUN_ID="49394607039", GITHUB_REPOSITORY="o/r")
        env.pop("P8_VERSION", None)
        r = subprocess.run(["sh", "core/ci/release.sh", *args], cwd=self.a, env=env, capture_output=True, text=True)
        with open(asked) as f:
            return r.returncode, r.stdout + r.stderr, [json.loads(l) for l in f]

    def verdict(self, **left: str) -> "tuple[str, str]":
        """What the last job prints, and the notes the release then has, when the platforms left these words."""
        where = os.path.join(os.path.dirname(self.a), "verdicts")
        shutil.rmtree(where); os.makedirs(where)
        for platform, words in left.items():
            with open(os.path.join(where, {"mac": "darwin-arm64", "linux": "linux-x86_64"}[platform]), "w") as f:
                f.write(words + "\n")
        code, said, asked = self.run("verdict", "0.0.19", where)
        assert code == 1, said  # red either way, because the release is not accepted
        return said, next(a[a.index("--notes") + 1] for a in asked if a[:2] == ["release", "edit"])

    def again(self) -> "tuple[str, list[str]]":
        """What the schedule's command says, and what it starts on the host."""
        code, said, asked = self.run("again")
        assert code == 0, said
        return said, [a[-1] for a in asked if "POST" in a]


@pytest.fixture
def release(tmp_path) -> Release:
    return Release(str(tmp_path))


def changed(jobs: list[dict], job: int, **to: object) -> list[dict]:
    return [dict(j, **to) if j["id"] == job else j for j in jobs]


def test_the_verdict_tells_nothing_tried_from_failed(release):
    """REL-35: when no runner was given for a platform the verdict and the notes say that nothing was tried and what
    follows, and when an acceptance ran and failed they say what failed and promise no other try."""
    said, notes = release.verdict(linux="accepted")
    assert "NOT ACCEPTED on darwin-arm64: no runner was given, so nothing was tried and nothing failed" in notes, notes
    assert "release 0.0.19 has no verdict yet" in said and "tried again by itself, after try 1 of 4" in notes, said + notes
    release.host(recorded(2))
    said, notes = release.verdict(linux="accepted", mac="core/ci/acceptance.sh did not pass. Item 4: the boards differ")
    assert "Item 4: the boards differ" in notes and "release 0.0.19 is not accepted" in said, said + notes
    assert "No verdict yet" not in notes and "by itself" not in notes, notes
    release.host(recorded(1))
    said, notes = release.verdict(linux="core/ci/acceptance.sh did not pass. Item 2: x")  # one failed and one was never tried
    assert "no runner was given" in notes and "No verdict yet" not in notes and "release 0.0.19 is not accepted" in said, said + notes
    release.host(None)
    said, notes = release.verdict(linux="accepted")
    assert "its acceptance did not run, and the host does not say why" in notes and "by itself" not in notes, notes


def test_a_release_nobody_tried_is_tried_again_a_bounded_number_of_times(release):
    """REL-36: a published release whose acceptance never began on a platform is tried again by itself, only the accept
    job that never began, until its run had four tries."""
    said, started = release.again()
    assert started == ["repos/o/r/actions/jobs/%d/rerun" % MAC], said
    prepared = [{"name": "Set up job", "conclusion": "success"}, {"name": "What a stranger's machine needs", "conclusion": "failure"},
                {"name": "Install the published package and carry out the acceptance", "conclusion": "skipped"}]
    release.host(changed(recorded(1), MAC, conclusion="failure", runner_id=7, steps=prepared))
    assert release.again()[1] == ["repos/o/r/actions/jobs/%d/rerun" % MAC]  # a runner that could not be prepared tried nothing either
    linux = next(j["id"] for j in recorded(1) if j["name"] == "accept (ubuntu-24.04)")
    release.host(changed(recorded(1), linux, conclusion="cancelled", runner_id=0, steps=[]))
    assert release.again()[1] == ["repos/o/r/actions/runs/49394607039/rerun-failed-jobs"]
    for tries, more in ((3, 1), (4, 0)):
        release.host([dict(j, run_attempt=tries) for j in recorded(1)])
        said, started = release.again()
        assert len(started) == more, said
    assert "only a person tries again" in said and "only a person tries again" in release.verdict(linux="accepted")[1], said


def test_a_release_that_failed_is_never_tried_again_by_itself(release):
    """REL-37: a run in which an acceptance ran and did not pass is not tried again, also when a later try of it was given
    no runner, and neither is one whose build failed, that somebody cancelled, or that is still going."""
    release.host(recorded(2))
    said, started = release.again()
    assert started == [] and "the acceptance ran and did not pass in accept (macos-latest)" in said, said
    later = [dict(j, run_attempt=3) for j in recorded(1)]
    release.host(recorded(2) + later)
    assert release.again()[1] == []
    pack = next(j["id"] for j in recorded(1) if j["name"].startswith("pack (macos"))
    release.host(changed(recorded(1), pack, conclusion="failure"))
    said, started = release.again()
    assert started == [] and "pack (macos-latest, 25) did not succeed" in said, said
    for state in ("completed cancelled", "in_progress null", "queued null"):
        release.host(recorded(1), state)
        assert release.again()[1] == [], state


def test_only_the_newest_release_is_tried_again(release):
    """REL-38: a release that a newer version on main or on origin has overtaken is not tried again, nor one that is
    accepted, and the host is not even asked."""
    release.version("0.0.20")  # on main, not published yet
    code, said, asked = release.run("again")
    assert code == 0 and asked == [] and "main is at 0.0.20 and the newest published release is 0.0.19" in said, said
    release.tag("v0.0.20")  # published, and the last run the host knows is still that of 0.0.19
    said, started = release.again()
    assert started == [] and "was not for 0.0.20" in said, said
    release.version("0.0.19")
    assert release.run("again")[2] == []
    git(release.a, "push", "-q", "origin", ":refs/tags/v0.0.20"); release.tag("accepted/v0.0.19")
    code, said, asked = release.run("again")
    assert code == 0 and asked == [] and "0.0.19 is accepted" in said, said


def test_the_workflows_hold_what_the_decision_reads():
    """REL-39: the step that release_tries.py looks for is the one p8-release.yml runs the acceptance in, and the workflow
    that tries again only calls release.sh, on a Linux runner, with the two permissions it needs."""
    def read(*path: str) -> str:
        with open(os.path.join(REPO, *path)) as f:
            return f.read()
    step = read("core", "ci", "release_tries.py").split('ACCEPTANCE = "')[1].split('"')[0]
    release, again = read(".github", "workflows", "p8-release.yml"), read(".github", "workflows", "p8-release-again.yml")
    assert "- name: %s\n        run: core/ci/release.sh accept " % step in release
    assert release.count("\n  accept:\n") == 1 and "\n  accepted:\n" in release and "os: [macos-latest, ubuntu-24.04]" in release
    granted = [l.split("#")[0].strip() for l in again.split("permissions:\n")[1].split("\n\n")[0].splitlines()]
    assert granted == ["contents: read", "actions: write"]
    assert [l.strip() for l in again.splitlines() if "run:" in l] == ["run: core/ci/release.sh again"]
    assert [l.strip() for l in again.splitlines() if "runs-on:" in l] == ["runs-on: ubuntu-24.04"]
