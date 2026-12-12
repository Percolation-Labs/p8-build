"""Contract tests for Orders. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeMoney, FakeOrders, FakePayments, FakeStock, FakeStore, FixedClock, ListLog
from shop.orders.interface import Line, OrderError
from shop.stock.interface import Level
from tests.util import KINDS, await_contract, real, takes


class World:
    def __init__(self, kind, build):
        self.kind = kind
        self.store, self.stock, self.payments = FakeStore(), FakeStock(), FakePayments()
        self.stock.receive("tea", 5)
        self.stock.receive("cup", 2)
        self.build = build
        self.orders = self.again()

    def again(self):
        if self.kind == "fake":
            return FakeOrders(self.stock, self.payments)
        return build_orders(self.build, self.store, self.stock, self.payments, ListLog())


def build_orders(build, store, stock, payments, log):
    """Orders built to the money contract, or to the contract before it while the real orders is being rebuilt."""
    deps = [store, stock, payments, FixedClock(), log]
    return build(*deps, FakeMoney()) if takes(build, "money") else build(*deps)


@pytest.fixture(params=KINDS)
def w(request):
    return World(request.param, None if request.param == "fake" else real("orders"))


TEA2 = Line("tea", 2, 300)
CUP1 = Line("cup", 1, 250)


def test_a_refused_line_undoes_the_order(w):
    """ORD-2: if a line cannot be reserved, earlier lines are released and nothing is charged."""
    with pytest.raises(OrderError):
        w.orders.place("o1", [TEA2, Line("cup", 3, 250)])
    assert w.stock.level("tea") == Level("tea", 5, 0)
    assert w.stock.level("cup") == Level("cup", 2, 0)
    assert w.payments.status("pay-o1") is None
    assert w.orders.get("o1") is None


def test_empty_and_duplicate_orders_are_refused(w):
    """ORD-3: an empty order or a used id raises OrderError and reserves nothing."""
    with pytest.raises(OrderError):
        w.orders.place("o1", [])
    w.orders.place("o1", [TEA2])
    with pytest.raises(OrderError):
        w.orders.place("o1", [TEA2])
    assert w.stock.level("tea") == Level("tea", 5, 2)


def test_a_failed_charge_or_a_bad_quantity_undoes_the_order(w):
    """ORD-7: if the charge fails, place releases every line, keeps no order and raises OrderError.
    ORD-8: a line whose quantity is not positive is refused the same way, with nothing charged."""
    for lines in [[TEA2, Line("cup", 1, -600)], [TEA2, Line("cup", 0, 250)], [TEA2, Line("cup", -1, 250)]]:
        with pytest.raises(OrderError):
            w.orders.place("o1", lines)
        assert w.stock.level("tea") == Level("tea", 5, 0)
        assert w.stock.level("cup") == Level("cup", 2, 0)
        assert w.payments.status("pay-o1") is None
        assert w.orders.get("o1") is None


def test_cancel_releases_and_refunds(w):
    """ORD-4: cancel releases every line and refunds the payment, once.
    ORD-5: cancel of an unknown order raises OrderError and get returns None.
    ORD-9: total is the sum of price * qty over the order's lines, before and after cancel; unknown id raises OrderError."""
    w.orders.place("o1", [TEA2, CUP1])
    o = w.orders.cancel("o1")
    assert o.status == "cancelled"
    assert w.stock.level("tea") == Level("tea", 5, 0)
    assert w.payments.status("pay-o1").status == "refunded"
    w.stock.reserve("tea", 1)
    assert w.orders.cancel("o1") == o
    assert w.stock.level("tea") == Level("tea", 5, 1)
    assert w.orders.get("nope") is None
    with pytest.raises(OrderError):
        w.orders.cancel("nope")
    if w.kind == "real":
        await_contract(w.build, "money")
    assert w.orders.total("o1") == 850
    w.orders.place("o2", [TEA2, CUP1])
    assert w.orders.total("o2") == 850
    with pytest.raises(OrderError):
        w.orders.total("nope")


def test_orders_persist_in_the_store(w):
    """ORD-6: a second Orders built on the same store sees the same orders."""
    if w.kind == "fake":
        pytest.skip("fakes do not persist")
    o = w.orders.place("o1", [TEA2])
    assert w.again().get("o1") == o
    assert set(w.store.tables) == {"orders"}

def test_orders_reports_what_it_did():
    """ASP-2: place and cancel each write to the log they were given."""
    log, stock = ListLog(), FakeStock()
    stock.receive("tea", 5)
    orders = build_orders(real("orders"), FakeStore(), stock, FakePayments(), log)
    for act in [lambda: orders.place("o1", [TEA2]), lambda: orders.cancel("o1")]:
        before = len(log.events)
        act()
        assert len(log.events) > before
