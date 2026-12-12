"""Contract tests for Money. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeMoney
from tests.util import KINDS, real

NOT_AMOUNTS = [-1, 1.0, True, "1", None]


@pytest.fixture(params=KINDS)
def money(request):
    return FakeMoney() if request.param == "fake" else real("money")()


def test_add_and_times_give_whole_pence(money):
    """MNY-1: add and times work on whole pence and return an int."""
    assert money.add(300, 250) == 550 and money.add(0, 0) == 0
    assert money.times(300, 2) == 600 and money.times(300, 0) == 0
    assert type(money.add(1, 2)) is int and type(money.times(1, 2)) is int


def test_add_and_times_refuse_what_is_not_an_amount(money):
    """MNY-2: add and times raise ValueError on a negative or non-int argument, in either place."""
    for bad in NOT_AMOUNTS:
        for call in [lambda: money.add(bad, 1), lambda: money.add(1, bad), lambda: money.times(bad, 1), lambda: money.times(1, bad)]:
            with pytest.raises(ValueError):
                call()


def test_parse_reads_text_as_pence(money):
    """MNY-3: parse turns digits with at most two decimals into pence."""
    cases = {"12.50": 1250, "12.5": 1250, "12": 1200, "0.05": 5, "0": 0, "007.10": 710}
    for text, pence in cases.items():
        assert money.parse(text) == pence and type(money.parse(text)) is int


def test_parse_refuses_anything_else(money):
    """MNY-4: parse raises ValueError on text that is not a price, and on a value that is not text."""
    for bad in ["12.5.0", "abc", "-1.00", "+1.00", "1.234", "", ".5", "12.", " 1.00", "1.00\n", "1,00", "1e2", "١٢", 1250, 12.5, None]:
        with pytest.raises(ValueError):
            money.parse(bad)


def test_format_writes_two_decimals(money):
    """MNY-5: format writes non-negative pence with exactly two decimals, parse reads it back, anything else is refused."""
    cases = {1250: "12.50", 5: "0.05", 0: "0.00", 100: "1.00", 123456: "1234.56"}
    for pence, text in cases.items():
        assert money.format(pence) == text and money.parse(text) == pence
    for bad in NOT_AMOUNTS:
        with pytest.raises(ValueError):
            money.format(bad)
