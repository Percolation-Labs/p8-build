"""Stories of the state file: the whole live state of a project in one file on the board, read with one fetch."""
import json, subprocess, sys

from story_kit import ENV, P8, designed, git, p8


def out(repo: str, *args: str, **env: str) -> str:
    return subprocess.run(["git", *args], cwd=repo, capture_output=True, text=True, check=True, env=dict(ENV, **env)).stdout.strip()


def state(origin: str) -> dict:
    return json.loads(out(origin, "show", "p8-board:a/state.json"))


def test_one_fetch_reads_who_is_working(tmp_path):
    """STATE-1: origin holds the whole state in one file, written in the commit of every event and by no other commit,
    an event reaches origin whichever command made it, and p8 status says the same from local refs with no network. With TOOL-10, it takes the name of the agent that asks."""
    a, origin = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git")
    for card, who in (("store", "Ada"), ("orders", "Bram")):
        p8(a, "claim", card, "--agent", who)
        p8(a, "progress", card, "--agent", who, "--step", "2", "--of", "4", "--note", "half way")
    p8(a, "need", "demo/orders/interface.py", "--agent", "Cal", "--why", "a count")  # no sync of its own: the tool pushes it
    kept = state(origin)
    said = subprocess.run([sys.executable, P8, "status", "--agent", "Ada"], cwd=a, capture_output=True, text=True, env=dict(ENV, P8_OFFLINE="1")).stdout
    assert "2 agents working of" in said and "the machine can serve" in said and "processors)" in said and ": Ada, Bram" in said
    assert "step 2 of 4: half way" in said and "1 unclaimed needs" in said
    assert "store: in hand " in said and "= staffed " in said and " + machine " in said and " + worked " in said  # where the minutes went
    assert kept["working"] == ["Ada", "Bram"] and kept["needs_unclaimed"]["count"] == 1 and kept["trunk"]["commit"] == out(a, "rev-parse", "HEAD")
    assert [(h["agent"], h["card"], h["module"], h["step"], h["of"]) for h in kept["agents"]] == [("Bram", "orders", "orders", 2, 4), ("Ada", "store", "store", 2, 4)]
    assert out(origin, "log", "--format=%h", "p8-board", "--", "a/state.json").count("\n") + 1 == int(out(origin, "rev-list", "--count", "p8-board"))


def test_an_agent_is_working_blocked_or_a_fault(tmp_path):
    """STATE-2: the holder of a card reads as working, as blocked on what it named, or as a fault line when nothing was
    heard from it. Events made apart on two machines both survive a sync, and a card with fields missing still reads."""
    a, origin, b = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "sync")
    git(str(tmp_path), "clone", "-q", origin, b)
    p8(b, "board")
    for where, card, who in ((a, "store", "Ada"), (b, "orders", "Bram")):  # each machine moves before either has synced
        assert subprocess.run([sys.executable, P8, "claim", card, "--agent", who], cwd=where, env=dict(ENV, P8_OFFLINE="1"), capture_output=True).returncode == 0
    p8(a, "sync")
    assert "dropped" not in p8(b, "sync")
    blob = subprocess.run(["git", "hash-object", "-w", "--stdin"], cwd=b, input='{"status": "doing", "owner": "Old"}\n', capture_output=True, text=True).stdout.strip()
    idx = str(tmp_path / "idx")
    out(b, "read-tree", "p8-board", GIT_INDEX_FILE=idx); out(b, "update-index", "--add", "--cacheinfo", "100644,%s,a/cards/old.json" % blob, GIT_INDEX_FILE=idx)
    old = out(b, "-c", "user.name=x", "-c", "user.email=x@x", "commit-tree", out(b, "write-tree", GIT_INDEX_FILE=idx), "-p", "p8-board", "-m", "a card from before")
    git(b, "update-ref", "refs/heads/p8-board", old)
    p8(b, "extend", "orders", "store", "--agent", "Bram", "--why", "needs the shelf", ok=False)
    kept = state(origin)
    assert {h["agent"]: h["state"] for h in kept["agents"]} == {"Ada": "working", "Bram": "blocked", "Old": "silent"}
    assert [h["reason"] for h in kept["agents"] if h["agent"] == "Bram"] == ["the module store is held by Ada"]
    assert any("no sign from Old for any minutes" in line for line in kept["faults"])
