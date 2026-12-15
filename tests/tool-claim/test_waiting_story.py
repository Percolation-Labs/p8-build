# covers: tool-claim, tool-record
"""Independent waiting and retired-need scenarios, each retaining its full assertions."""
from test_needs_story import (a_waiter_wakes_on_the_release,
                              a_wait_sees_what_an_open_sees, two_that_wait_on_each_other)


from test_flags_story import the_board_raises_every_flag_itself


def test_waiting_and_board_flags(tmp_path, monkeypatch):
    """Board flags, retired needs and waiters agree on ownership and release."""
    the_board_raises_every_flag_itself(tmp_path / "flags", monkeypatch)
    a_waiter_wakes_on_the_release(tmp_path)
    a_wait_sees_what_an_open_sees(tmp_path)
    two_that_wait_on_each_other(tmp_path)
