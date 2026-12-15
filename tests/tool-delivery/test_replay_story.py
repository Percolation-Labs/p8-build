# covers: tool-delivery, tool-claim
"""Replay recovery and verification remain independent of the initial following scenarios."""
from test_following_story import a_resolution_left_alone, a_replay_that_fails, a_verification_that_stands


def test_replay_preserves_work_and_verification(tmp_path):
    """TXN-26, TXN-27, TXN-34 and DONE-5: recovery loses no work or valid verification."""
    for part in (a_resolution_left_alone, a_replay_that_fails, a_verification_that_stands):
        (tmp_path / part.__name__).mkdir()
        part(tmp_path / part.__name__)
