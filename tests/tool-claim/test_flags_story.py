"""The story of flags: the board itself says what waits on someone, so no flag depends on a person remembering it."""
import os, subprocess, sys

from story_kit import ENV, P8, designed, p8

LATER = ("import sys, time; sys.path.insert(0, %r); from p8lib.record import all_cards; from p8lib.record.needs import needs; "
         "from p8lib.claim.flags import flags; print('\\n'.join(flags(all_cards(), needs(), time.time() + 1800)))" % os.path.dirname(P8))


def test_the_board_raises_every_flag_itself(tmp_path):
    """FLAG-1: p8 board prints a fault line for every card in hand past flow.card_minutes, every open card nobody has and every need unclaimed past them."""
    a = designed(tmp_path, "store,orders,api")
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
