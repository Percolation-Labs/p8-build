"""The story of flags: the board itself says what waits on someone, so no flag depends on a person remembering it."""
import os, subprocess, sys

from story_kit import ENV, P8, designed, git, p8, schematic

LATER = ("import sys, time; sys.path.insert(0, %r); from p8lib.record import all_cards; from p8lib.record.needs import needs; "
         "from p8lib.claim.flags import flags; print('\\n'.join(flags(all_cards(), needs(), time.time() + 1800)))" % os.path.dirname(P8))


def test_the_board_raises_every_flag_itself(tmp_path):
    """FLAG-1: p8 board prints a fault line for every card in hand past flow.card_minutes, every open card nobody has and every need unclaimed past them.
    With JOIN-1, merged here because both catch work that waits with nobody on it: a changed contract opens the card of the join."""
    a = designed(tmp_path, "store,orders,api")
    schematic(a, lambda s: s["arrows"].append(["api", "orders"]))
    git(a, "commit", "-q", "-am", "the api uses orders")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a total on an order")
    p8(a, "need", "tests/api/__init__.py", "--agent", "Ada", "--why", "a route")
    p8(a, "claim", "api", "--agent", "Bram")
    now = [l for l in p8(a, "board").splitlines() if l.startswith("fault line")]
    assert now == ["fault line: the card orders is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park."]  # nothing is late yet
    later = subprocess.run([sys.executable, "-c", LATER], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()  # the same board, half an hour on
    assert "fault line: the card store has been in the hands of Ada for 30 minutes, past the 10 of flow.card_minutes. Cut it smaller, or record what blocks it with p8 need." in later
    assert ("fault line: 1 need on demo/orders/interface.py, in the module contracts, which nobody holds, unclaimed for 30 minutes, past the 10 of "
            "flow.card_minutes. Asked by Ada. Take it: p8 take demo/orders/interface.py --agent <you>") in later
    assert any(l.startswith("fault line: 1 need on tests/api/__init__.py, held by Bram on card api, unclaimed for 30 minutes") for l in later)
    p8(a, "take", "tests/api/__init__.py", "--agent", "Bram")  # a need that was taken is no longer a flag
    later = subprocess.run([sys.executable, "-c", LATER], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()
    assert len(later) == 4 and not any("tests/api/__init__.py" in l for l in later)
    # JOIN-1: a commit that changes a contract other modules use opens a card for the module that builds them
    p8(a, "extend", "store", "contracts", "--agent", "Ada", "--why", "an order gets a total")
    for path in ("demo/orders/interface.py", "demo/store/interface.py"):
        with open(os.path.join(a, path), "a") as f:
            f.write("# changed\n")
    out = p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "orders: an order has a total")
    assert "opened card join-orders: the contract of orders changed and the join app builds what uses it. Put an agent on it: p8 claim join-orders --agent <agent>" in out
    board = p8(a, "board")
    assert "The app builds the users of a changed contract: orders is used by api" in board  # store's contract has no user, so it joins nothing
    assert "fault line: the card join-orders is open and in nobody's hands." in board
    with open(os.path.join(a, "demo/orders/interface.py"), "a") as f:
        f.write("# changed again\n")
    out = p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "orders: the total is in pence")
    assert "The join app is on card join-orders, open, so put an agent on it." in out and "join-orders-2" not in p8(a, "board")
