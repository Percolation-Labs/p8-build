# covers: tool-sync, tool-export, tool-record, cli
"""Stories of the state file: the whole live state of a project in one file on the board, read with one fetch."""
import json, os, subprocess, sys

from story_kit import ENV, P8, clock, designed, git, p8, schematic

LATER = """
import runpy, sys, time
on, awake = 60 * float(sys.argv.pop(1)), time.clock_gettime
later = time.time() + on
time.time = lambda: later
time.clock_gettime = lambda clock: awake(clock) + on  # and the machine was awake all that time: it did not sleep
sys.argv[0] = %r
runpy.run_path(sys.argv[0], run_name="__main__")
""" % P8  # the tool as it answers that many minutes from now


CLOSED = ("import sys; sys.path.insert(0, %r); import p8lib.export.state; from p8lib.record import event; event('done', agent=%%r, card='bills')"
          % os.path.dirname(P8))  # a done on the record, as the tool writes one, for a card nobody held here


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
    """STATE-7: the holder of a card reads as working, as blocked on a need it named or on a file or contract it was refused
    while another card holds it, until it is granted another, or as a fault line when nothing was heard from it. Events made apart on two machines both survive a sync, and a card with its optional fields missing and
    no module in its surface, as a card from before surfaces is kept, still reads."""
    a, origin, b = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "sync")
    git(str(tmp_path), "clone", "-q", origin, b)
    p8(b, "status", "--cards")
    for where, card, who in ((a, "store", "Ada"), (b, "orders", "Bram")):  # each machine moves before either has synced
        assert subprocess.run([sys.executable, P8, "claim", card, "--agent", who], cwd=where, env=dict(ENV, P8_OFFLINE="1"), capture_output=True).returncode == 0
    p8(a, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada")
    p8(a, "sync")
    assert "dropped" not in p8(b, "sync")
    blob = subprocess.run(["git", "hash-object", "-w", "--stdin"], cwd=b, input='{"id": "old", "module": "store", "owner": "Old", "status": "doing", "surface": [], "title": "a card from before"}\n', capture_output=True, text=True).stdout.strip()
    idx = str(tmp_path / "idx")
    out(b, "read-tree", "p8-board", GIT_INDEX_FILE=idx); out(b, "update-index", "--add", "--cacheinfo", "100644,%s,a/cards/old.json" % blob, GIT_INDEX_FILE=idx)
    old = out(b, "-c", "user.name=x", "-c", "user.email=x@x", "commit-tree", out(b, "write-tree", GIT_INDEX_FILE=idx), "-p", "p8-board", "-m", "a card from before")
    git(b, "update-ref", "refs/heads/p8-board", old)
    p8(b, "claim", "orders", "--module", "store", "--agent", "Bram", "--why", "needs the shelf")  # granted: a module is where a card may work
    refused = p8(b, "open", "orders", "demo/store/_impl/__init__.py", "--agent", "Bram", ok=False)  # the file Ada has open is hers
    assert "held by Ada on card store" in refused and "Its lease runs out in" in refused
    kept = state(origin)
    assert {h["agent"]: h["state"] for h in kept["agents"]} == {"Ada": "working", "Bram": "blocked", "Old": "silent"}
    assert {r["agent"]: r["state"] for r in kept["roster"]} == {"Ada": "working", "Bram": "blocked", "Old": "stopped"}
    assert [h["reason"] for h in kept["agents"] if h["agent"] == "Bram"] == ["the file demo/store/_impl/__init__.py is held by Ada"]
    assert any("no sign from Old for any minutes" in line for line in kept["faults"])
    p8(b, "open", "orders", "demo/store/_impl/words.py", "--agent", "Bram")  # another file of the store is free, and Bram works on
    assert {h["agent"]: h["state"] for h in state(origin)["agents"]}["Bram"] == "working"


def test_every_agent_is_in_exactly_one_state(tmp_path):
    """STATE-4: p8 status gives each agent once and in one state: working, blocked, finished, or stopped when it fell silent
    past flow.quiet_minutes. With STATE-5, p8 status --cards and the state file on origin say the same, and STATE-6, a card queued behind one in play waits for no agent.
    STATE-8: a card waits for an agent once it was free to take for longer than flow.card_minutes, and open_cards in the state file names every open card."""
    a, origin = designed(tmp_path, "store,orders,bills", origin=True), str(tmp_path / "origin.git")

    def after(minutes: int, *args: str) -> str:
        with clock(minutes):  # for the core, which reads no time of this Python
            env = dict(ENV, P8_OFFLINE="1", P8_CLOCK=os.environ["P8_CLOCK"])
            return subprocess.run([sys.executable, "-c", LATER, str(minutes), *args], cwd=a, capture_output=True, text=True, env=env, check=True).stdout

    def states(minutes: int) -> dict[str, str]:
        rows = json.loads(after(minutes, "status", "--json"))["roster"]
        assert len({r["agent"] for r in rows}) == len(rows)
        return {r["agent"]: r["state"] for r in rows}

    def contracted(s: dict) -> None:  # shelf and store were cut with the store's contract, so one waits for the other
        s["cards"].append({"id": "shelf", "module": "store", "title": "A shelf", "surface": ["store"], "contract": ["store"]})
        next(c for c in s["cards"] if c["id"] == "store")["contract"] = ["store"]
    schematic(a, contracted)
    p8(a, "set", "flow.card_minutes", "5")  # a card may run past its minutes while its holder is heard from, inside flow.quiet_minutes (10)
    git(a, "commit", "-q", "-am", "a second card on the store"); p8(a, "init")
    assert state(origin)["open_cards"] == ["bills", "orders", "shelf", "store"]
    assert json.loads(after(6, "status", "--json"))["open_unheld"] == state(origin)["open_cards"] and state(origin)["open_unheld"] == []  # STATE-8
    for who, role in (("Ada", "builder"), ("Bram", "builder"), ("coord2", "coordinator"), ("Dee", "builder")):
        p8(a, "roster", "--agent", who, "--role", role, "--at", "local")
    p8(a, "claim", "store", "--agent", "Ada"); p8(a, "claim", "orders", "--agent", "Bram")
    p8(a, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada")
    p8(a, "claim", "orders", "--module", "store", "--agent", "Bram", "--why", "needs the shelf")
    p8(a, "open", "orders", "demo/store/_impl/__init__.py", "--agent", "Bram", ok=False)
    p8(a, "roster", "--agent", "Bo", "--was", "Bram")  # renamed with a card in hand, which stays in the old name
    p8(a, "roster", "--agent", "Toby", "--was", "coord2")
    for who in ("Dee", "Eve", "Toby"):  # each closed a card: Eve never announced herself, and a coordinator's work is no card
        subprocess.run([sys.executable, "-c", CLOSED % who], cwd=a, check=True, env=ENV)
    p8(a, "sync")
    now = {"Ada": "working", "Bo": "blocked", "Dee": "finished", "Eve": "finished", "Toby": "working"}
    assert states(0) == now == {r["agent"]: r["state"] for r in state(origin)["roster"]}
    assert json.loads(after(6, "status", "--json"))["open_unheld"] == ["bills"] and state(origin)["open_cards"] == ["bills", "shelf"]  # STATE-6: Ada holds the contract shelf was cut with, so shelf is queued
    assert states(7) == {"Ada": "working", "Bo": "blocked", "Dee": "finished", "Toby": "working"}  # past flow.card_minutes, inside the lease
    assert states(11) == {"Ada": "stopped", "Bo": "stopped", "Dee": "finished", "Toby": "stopped"}
    said = after(11, "status")
    assert "Ada (builder, local) has stopped on store" in said and "Bo (was Bram; builder, local) has stopped on orders" in said
    assert "0 agents working of" in said and "3 stopped, 1 finished" in said and "Toby (was coord2; coordinator, local) has stopped" in said
    board = p8(a, "status", "--cards")
    assert "Ada (builder, local) is working on store" in board and "Bo (was Bram; builder, local) is blocked on orders" in board
    assert board.count("coord2") == 1 and "Eve just finished bills" in board
