"""Contract tests for Stock. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeStock, FakeStore, ListLog
from shop.stock.interface import Level, OutOfStock
from tests.util import KINDS, real


class Maker:
    def __init__(self, kind):
        self.kind = kind
        self.build = None if kind == "fake" else real("stock")

    def __call__(self, store=None):
        return FakeStock() if self.kind == "fake" else self.build(store or FakeStore(), ListLog())


@pytest.fixture(params=KINDS)
def make(request):
    return Maker(request.param)


def test_receive_adds_to_on_hand(make):
    """STK-1: receive adds to on_hand and rejects a non-positive qty."""
    s = make()
    assert s.receive("tea", 5) == Level("tea", 5, 0)
    assert s.receive("tea", 2) == Level("tea", 7, 0)
    with pytest.raises(ValueError):
        s.receive("tea", 0)


def test_reserve_cannot_exceed_available(make):
    """STK-3: reserve raises OutOfStock and changes nothing when qty exceeds available."""
    s = make()
    s.receive("tea", 5)
    assert s.reserve("tea", 3) == Level("tea", 5, 3)
    with pytest.raises(OutOfStock):
        s.reserve("tea", 3)
    assert s.level("tea") == Level("tea", 5, 3)
    assert s.reserve("tea", 2) == Level("tea", 5, 5)
    with pytest.raises(OutOfStock):
        s.reserve("tea", 1)
    assert s.level("tea").available == 0


def test_release_never_goes_below_zero(make):
    """STK-4: release lowers reserved, never below zero."""
    s = make()
    s.receive("tea", 5)
    s.reserve("tea", 2)
    assert s.release("tea", 1) == Level("tea", 5, 1)
    assert s.release("tea", 10) == Level("tea", 5, 0)
    assert s.release("tea", 1) == Level("tea", 5, 0)
    assert s.level("tea") == Level("tea", 5, 0)


def test_a_quantity_that_is_not_positive_is_rejected(make):
    """STK-6: reserve and release reject a quantity that is not positive with ValueError and change nothing."""
    s = make()
    s.receive("tea", 5)
    s.reserve("tea", 2)
    for act in [s.reserve, s.release]:
        for qty in [0, -1]:
            with pytest.raises(ValueError):
                act("tea", qty)
    assert s.level("tea") == Level("tea", 5, 2)


def test_levels_persist_in_the_store(make):
    """STK-5: a second Stock built on the same store sees the same levels."""
    if make.kind == "fake":
        pytest.skip("fakes do not persist")
    store = FakeStore()
    a = make(store)
    a.receive("tea", 5)
    a.reserve("tea", 2)
    assert make(store).level("tea") == Level("tea", 5, 2)
    assert set(store.tables) == {"stock"}

def test_stock_reports_what_it_did():
    """ASP-2: receive, reserve and release each write to the log they were given."""
    log = ListLog()
    s = real("stock")(FakeStore(), log)
    for act in [lambda: s.receive("tea", 5), lambda: s.reserve("tea", 2), lambda: s.release("tea", 1)]:
        before = len(log.events)
        act()
        assert len(log.events) > before
