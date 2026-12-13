"""The story of cutting: a card reaches the schematic and the board in one step, and an honest board says what waits."""
import json, os, subprocess

from story_kit import designed, more, p8, put, run, status


def test_a_card_is_cut_in_one_step_and_the_board_says_what_waits(tmp_path):
    """CUT-1: p8 cut draws a card in the schematic, commits that one change and opens the card on the board, whatever else is uncommitted.
    With CUT-5, the cards that are done leave the drawing with the next cut, and nothing that reads a card loses it."""
    a = designed(tmp_path, "store,orders")
    p8(a, "claim", "store", "--agent", "Ada")
    put(a, "store", "Ada", more(a, "tests/store/__init__.py", "# Ada's work, not committed\n"))
    out = p8(a, "cut", "store-totals", "--module", "store", "--title", "The store totals its items", "--surface", "store", "--accept", "a total prints", "--agent", "Cora")
    assert "queued behind store: the module store is held by Ada" in out
    p8(a, "cut", "orders-notes", "--module", "orders", "--title", "An order keeps a note", "--surface", "orders", "--after", "store", "--agent", "Cora")
    log = subprocess.run(["git", "log", "-2", "--format=%s|%an|%(trailers:key=Cut,valueonly)", "--name-only"], cwd=a, capture_output=True, text=True).stdout.split()
    assert "card: An order keeps a note|Cora|orders-notes".split() == log[:len("card: An order keeps a note|Cora|orders-notes".split())]
    assert log.count(".p8/schematic.json") == 2 and status(a) == " M tests/store/__init__.py\n"  # each cut is one commit of one file, and nothing of it is left over
    with open(os.path.join(a, ".p8/schematic.json")) as f:
        drawn = [c["id"] for c in json.load(f)["cards"]]
    assert drawn[drawn.index("store") + 1] == "orders-notes" and drawn[-1] == "store-totals"
    r = run(a, "cut", "x", "--module", "nowhere", "--title", "t", "--surface", "store,nowhere", "--agent", "Cora")
    assert r.returncode == 1 and "no module nowhere in the schematic. Nothing was cut." in r.stderr  # CUT-2
    put(a, "store", "Ada", {"demo/store/_impl/__init__.py": "def build() -> object:\n    return object()\n"})
    out = p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "store: a line")  # no --leave-unowned: the cuts left nothing in the way
    assert out.splitlines()[-1].startswith("committed") and "not committed" not in out
    # CUT-3: a card behind a card in play is queued, not idle. WAIT-1: a card its holder set waiting on others is not late.
    board = p8(a, "board")
    assert "    queued behind store" in board and "the card store-totals is open and in nobody's hands" not in board
    assert "the card orders-notes is open and in nobody's hands" in board
    p8(a, "claim", "orders", "--agent", "Bram")
    assert run(a, "park", "orders", "--why", "idle").returncode == 1  # a card in hand is parked only as waiting, by its holder
    p8(a, "park", "orders", "--agent", "Bram", "--on", "store", "--why", "needs the store's totals")
    board = p8(a, "board")
    assert "    waiting on store: needs the store's totals" in board and "the card orders has been in the hands" not in board
    p8(a, "verify", "--agent", "Ada"); p8(a, "done", "store", "--agent", "Ada")  # committed with --no-verify, so verified before it closes
    p8(a, "cut", "store-rows", "--module", "store", "--title", "The store keeps its rows", "--surface", "store", "--after", "store", "--agent", "Cora")
    with open(os.path.join(a, ".p8/schematic.json")) as f:
        assert [c["id"] for c in json.load(f)["cards"]] == ["store-rows", "orders-notes", "orders", "store-totals"]  # CUT-5: in the place it was given
    assert "out of the drawing: store.\n" in subprocess.run(["git", "log", "-1", "--format=%B"], cwd=a, capture_output=True, text=True).stdout
    assert "the card store exists" in run(a, "cut", "store", "--module", "store", "--title", "t", "--surface", "store", "--agent", "Cora").stderr
    assert "0 outside their box" in p8(a, "audit") and "claimed orders" in p8(a, "claim", "orders", "--agent", "Bram")
