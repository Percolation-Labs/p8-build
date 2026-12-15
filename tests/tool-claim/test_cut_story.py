# covers: tool-claim
"""The story of cutting: a card reaches the schematic and the board in one step, and an honest board says what waits."""
import json, os, subprocess, sys

from story_kit import ENV, P8, clock, designed, git, head, more, p8, put, run, schematic, status


def cut(a: str, card: str) -> "subprocess.CompletedProcess[str]":
    """A cut of one more card for the store, whatever became of it."""
    return run(a, "cut", card, "--module", "store", "--title", "One more", "--surface", "store", "--agent", "Cora")


def refused(a: str, card: str) -> str:
    """What a cut at a cap is told, after seeing that it drew nothing, committed nothing and wrote nothing on the board."""
    def stands() -> list[str]:
        return [head(a), status(a), subprocess.run(["git", "rev-parse", "p8-board"], cwd=a, capture_output=True, text=True).stdout]
    was, r = stands(), cut(a, card)
    assert r.returncode == 1 and "Nothing was cut" in r.stderr and stands() == was, r.stdout + r.stderr
    return r.stderr


def does(a: str, said: str, start: str) -> str:
    """Run the first command of a batch that starts so, exactly as the refusal printed it."""
    line = next(l for l in said.splitlines() if l.startswith("  " + start)).split("   (")[0]
    return p8(a, *line.split()[1:])


def capped(a: str) -> None:
    """CUT-9: twenty cards are open, eighteen of them on the orders. Each cap refuses with its count and its batch, the
    batch's own commands make room, and a take puts needs on a new card even with the board at both caps."""
    schematic(a, lambda s: s["cards"].extend({"id": "more-%d" % n, "module": "orders", "title": "More", "surface": ["orders"]} for n in range(17)))
    git(a, "commit", "-q", "-am", "seventeen more cards"); p8(a, "init")
    said = refused(a, "one-more")
    assert "the board has 20 open cards and the cap is 20." in said and "the 18 in the module orders" in said and "and 13 more like these" in said
    assert said.index("p8 claim orders-notes") < said.index("p8 claim more-0") and "store-rows" not in said  # oldest first, and only the batch
    p8(a, "park", "more-0", "--why", "covered by orders-notes")  # a parked card is not open
    assert p8(a, "status", "--parked").splitlines() == ["more-0             More", "    waits: covered by orders-notes", "1 cards on the roadmap"]  # P8-28
    assert run(a, "roadmap").stderr == "p8: there is no command roadmap any more. Use: p8 status --parked\n"
    assert cut(a, "one-more").returncode == 0
    p8(a, "set", "flow.max_open_needs", "3")
    for path in ("demo/orders/interface.py", "tests/orders/__init__.py", "demo/store/interface.py"):  # the contracts module owns the first and last
        p8(a, "need", path, "--agent", "Ada", "--why", "a word on " + path)
    said = refused(a, "two-more")
    assert "the board has 20 open cards" in said and "the board has 3 open needs and flow.max_open_needs is 3." in said and "the 2 in the module contracts" in said
    assert "opened card needs-contracts" in does(a, said, "p8 needs --take demo/orders/interface.py")  # at both caps
    assert "attached to card needs-contracts" in does(a, said, "p8 needs --take demo/store/interface.py")  # two needs, one card
    said = refused(a, "two-more")
    assert "open needs" not in said and "the board has 21 open cards" in said
    for n in (1, 2):
        p8(a, "park", "more-%d" % n, "--why", "covered by orders-notes")
    assert cut(a, "two-more").returncode == 0


NO_LAND = """
import sys
sys.path.insert(0, sys.argv[1])
sys.argv = ["p8"] + sys.argv[2:]
import p8lib.check
said = p8lib.check.core_says
p8lib.check.core_says = lambda words, *more, **opts: None if words[0] == "land" else said(words, *more, **opts)
from p8lib.cli import main
main()
"""


def behind(a: str) -> None:
    """CUT-10: a cut that could not land its drawing in the shared folder moves no trunk, and a card the trunk draws
    already is not cut again, though the folder's drawing is behind it."""
    was = head(a)
    r = subprocess.run([sys.executable, "-c", NO_LAND, os.path.dirname(P8), "cut", "late", "--module", "store", "--title", "t", "--surface", "store", "--agent", "Cora"],
                       cwd=a, env=ENV, capture_output=True, text=True)
    assert r.returncode == 1 and "Nothing was cut" in r.stderr and head(a) == was, r.stdout + r.stderr
    path = os.path.join(a, ".p8", "schematic.json")
    before = open(path).read()
    schematic(a, lambda d: d["cards"].append({"id": "late", "module": "store", "title": "t", "surface": ["store"]}))
    git(a, "commit", "-q", "-m", "card: t", "--", ".p8/schematic.json")  # on the trunk, as the cut of #188 left it, and not on the board
    with open(path, "w") as f:
        f.write(before)  # the shared folder's drawing is behind the trunk's
    was = head(a)
    r = cut(a, "late")
    assert r.returncode == 1 and "is drawn in the last commit already" in r.stderr and "Nothing was cut" in r.stderr and head(a) == was, r.stdout + r.stderr


def test_a_card_is_cut_in_one_step_and_the_board_says_what_waits(tmp_path):
    """CUT-1: p8 cut draws a card in the schematic, commits that one change and opens the card on the board, whatever else is uncommitted.
    With CUT-5, the cards that are done leave the drawing with the next cut, and nothing that reads a card loses it.
    With CUT-9, a board at its cap on open cards or needs takes no new card, names the batch to deal with first, and opens again by dealing with it.
    With CUT-8, a card is queued only behind a card in play holding a contract it was cut with, never behind a shared module.
    With CUT-10, a cut that cannot land moves no trunk, and a card the trunk draws already is not cut twice.
    P8-28: p8 status --cards puts the cards on the board before the state, and --all the finished ones too; p8 status --parked
    gives the parked cards alone, each with why it waits."""
    a = designed(tmp_path, "store,orders")
    p8(a, "claim", "store", "--agent", "Ada")
    put(a, "store", "Ada", more(a, "tests/store/__init__.py", "# Ada's work, not committed\n"))
    out = p8(a, "cut", "store-totals", "--module", "store", "--title", "The store totals its items", "--surface", "store", "--accept", "a total prints", "--agent", "Cora")
    assert "queued behind" not in out  # CUT-8: it shares the module store with Ada's card, and no contract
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
    # CUT-8: a card that only shares a module with one in play is free to take, so going unstaffed is its fault line.
    with clock(11):
        board = p8(a, "status", "--cards")
    assert "queued behind" not in board and "the card store-totals is open and in nobody's hands" in board
    assert "the card orders-notes is open and in nobody's hands" in board
    p8(a, "claim", "orders", "--agent", "Bram")
    assert run(a, "park", "orders", "--why", "idle").returncode == 1  # a card in hand is parked only as waiting, by its holder
    p8(a, "park", "orders", "--agent", "Bram", "--on", "store", "--why", "needs the store's totals")
    board = p8(a, "status", "--cards")
    assert "    waiting on store: needs the store's totals" in board and "the card orders has been in the hands" not in board
    p8(a, "verify", "--agent", "Ada"); p8(a, "done", "store", "--agent", "Ada")  # committed with --no-verify, so verified before it closes
    p8(a, "cut", "store-rows", "--module", "store", "--title", "The store keeps its rows", "--surface", "store", "--after", "store", "--agent", "Cora")
    with open(os.path.join(a, ".p8/schematic.json")) as f:
        assert [c["id"] for c in json.load(f)["cards"]] == ["store-rows", "orders-notes", "orders", "store-totals"]  # CUT-5: in the place it was given
    assert "out of the drawing: store.\n" in subprocess.run(["git", "log", "-1", "--format=%B"], cwd=a, capture_output=True, text=True).stdout
    assert "the card store exists" in run(a, "cut", "store", "--module", "store", "--title", "t", "--surface", "store", "--agent", "Cora").stderr
    assert "claimed orders" in p8(a, "claim", "orders", "--agent", "Bram")
    capped(a)
    behind(designed(os.path.join(str(tmp_path), "behind"), "store"))
