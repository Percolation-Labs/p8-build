# covers: tool-heliograph
"""Story of p8 say: the bus takes words of a kind the board's Event type names, and refuses every other kind."""
import subprocess

from story_kit import designed, p8, run


def board_tip(a: str) -> str:
    return subprocess.run(["git", "rev-parse", "p8-board"], cwd=a, capture_output=True, text=True).stdout.strip()


def test_say_takes_a_kind_of_words_and_nothing_else(tmp_path):
    """BUS-10: p8 say puts on the record one message of a kind of words from an agent, its text given with --text or as
    words; any other kind is refused with the kinds it takes listed, and nothing is written."""
    a = designed(tmp_path)
    p8(a, "init-board")
    before = board_tip(a)
    refused = run(a, "say", "Ada here, local on the Mac", "--agent", "Ada", "--text", "hello")
    assert refused.returncode != 0 and "note, postmortem, roster, seen, steer, verification" in refused.stderr
    assert board_tip(a) == before
    p8(a, "say", "note", "--agent", "Ada", "--to", "Bob", "the words given as they are")
    p8(a, "say", "finding", "--agent", "Vic", "rule=R3", "where=demo/store", "--text", "a finding")
    heard = p8(a, "hear", "--to", "Bob", "--last", "1")
    assert "note" in heard and "the words given as they are" in heard
    assert run(a, "say", "postmortem", "--agent", "Ada", "--text", "no card").returncode != 0  # its card is a field it must have
