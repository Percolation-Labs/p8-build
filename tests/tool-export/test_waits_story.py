# covers: tool-export, tool-claim, tool-check
"""The story of who answers: what waits on somebody is judged by the core, and a tool with no core asks the installed release."""
import json, os, shutil, subprocess, sys

from story_kit import ENV, P8, clock, designed, git, p8

BARE = os.pathsep.join(d for d in os.environ["PATH"].split(os.pathsep) if not any(os.path.exists(os.path.join(d, p)) for p in ("p8", "p8b")))  # no p8 of this machine


def test_a_tool_with_no_core_asks_the_installed_release(tmp_path):
    """IDLE-2: p8 status and the state file name the open cards that wait as p8b status judges them.
    IDLE-3: where no p8b that runs here came with the tool, p8 status is answered by the p8 installed on this machine, and a
    board event carries the state file that one writes. With none installed, they end with one line that says what to do, and an event
    leaves the state file as it was.
    IDLE-4: the installed p8 is also found where a release puts it, when that folder is not on the PATH.
    CORE-41: who, hear, settings and clauses, which the core answers alone, are answered so too, also beside a p8b too old to know them.
    IDLE-5: an installed p8b that knows what waits answers it for such a tool, and decides no lease and no check for it."""
    a, bare, home = designed(tmp_path, "store,orders"), tmp_path / "bare", tmp_path / "home"
    for part in ("tools", os.path.join("core", "packs")):  # a checkout in which nobody built the core
        shutil.copytree(os.path.join(os.path.dirname(os.path.dirname(P8)), part), bare / part, ignore=shutil.ignore_patterns("__pycache__"))
    (home / ".local" / "bin").mkdir(parents=True)
    release = '#!/bin/sh\nif [ "$1" = state-file ]; then cat >/dev/null; echo \'{"open_unheld": ["as a release up to 0.0.21 writes it"]}\'; exit 0; fi\n'
    (home / ".local" / "bin" / "p8").write_text(release + 'exec "%s" "%s" "$@"\n' % (sys.executable, P8))  # a release that writes the state file itself
    os.chmod(home / ".local" / "bin" / "p8", 0o755)

    def cored(*args: str, release: bool = True, path: bool = True) -> "subprocess.CompletedProcess[str]":
        env = {**ENV, "HOME": str(home if release else tmp_path),
               "PATH": (str(home / ".local" / "bin") + os.pathsep if release and path else "") + BARE, "P8_CLOCK": os.environ["P8_CLOCK"]}
        return subprocess.run([sys.executable, str(bare / "tools" / "p8.py"), *args], cwd=a, capture_output=True, text=True, env=env)

    def kept() -> dict:
        return json.loads(subprocess.run(["git", "show", "p8-board:a/state.json"], cwd=a, capture_output=True, text=True, check=True).stdout)

    def told(said: str) -> None:
        for words in (("who", "demo/api", "notes.txt"), ("hear", "--kind", "claim,note", "--last", "2"), ("settings",), ("clauses",)):
            theirs = cored(*words, path=False)
            assert (theirs.returncode, theirs.stdout, theirs.stderr) == (0, p8(a, *words), said)
    p8(a, "claim", "store", "--agent", "Ada")
    old = "p8: no p8b came with this tool that runs here, so the installed release answers\n"
    with clock(11):
        told(old)
        assert "fault line: the card orders is open and in nobody's hands." in p8(a, "status", "--cards")
        ours, theirs = p8(a, "status"), cored("status")
        assert cored("status", path=False).stdout.splitlines()[:-1] == ours.splitlines()[:-1]  # installed, and not on the PATH
        assert theirs.returncode == 0 and theirs.stdout.splitlines()[:-1] == ours.splitlines()[:-1] and "1 open cards with no agent: orders" in ours
        assert theirs.stderr == "p8: no p8b came with this tool that runs here, so the installed release answers\n"
        assert "the card orders is open and in nobody's hands" in cored("status", "--cards").stdout
        assert cored("say", "note", "--agent", "Ada", "--text", "with a release").returncode == 0 and kept()["open_unheld"] == ["as a release up to 0.0.21 writes it"]
    core, asked = os.path.join(os.path.dirname(os.path.dirname(P8)), "core", "_build", "install", "default", "bin", "p8b"), tmp_path / "asked"
    (home / ".local" / "bin" / "p8b").write_text('#!/bin/sh\necho "$1" >> "%s"\nexec "%s" "$@"\n' % (asked, core))
    os.chmod(home / ".local" / "bin" / "p8b", 0o755)
    with clock(11):
        told("")
        asked.unlink()
        theirs = cored("status", path=False)
        assert theirs.returncode == 0 and theirs.stderr == "" and theirs.stdout.splitlines()[:-1] == p8(a, "status").splitlines()[:-1]
        assert cored("say", "note", "--agent", "Ada", "--text", "by the core").returncode == 0 and kept()["open_unheld"] == ["orders"]
        assert cored("check").returncode == 1 and "nothing was checked" in cored("check").stderr
        cored("claim", "orders", "--agent", "Bo")
        assert set(asked.read_text().split()) == {"status"}
    (home / ".local" / "bin" / "p8b").write_text('#!/bin/sh\necho "p8b: unknown command $1" >&2\nexit 2\n')
    with clock(11):
        told(old)
        assert cored("hear", release=False).returncode == 1 and "dune build --root core" in cored("hear", release=False).stderr
        assert p8(a, "hear", "--last", "none", ok=False) == "" and p8(a, "who", "--when", "x", ok=False) == ""
    before = kept()
    with clock(12):
        none = cored("status", release=False)
        assert none.returncode == 1 and none.stdout == "" and none.stderr.count("\n") == 1 and "dune build --root core" in none.stderr
        assert cored("say", "note", "--agent", "Ada", "--text", "with none", release=False).returncode == 0 and kept() == before
    git(a, "fsck", "--connectivity-only")
