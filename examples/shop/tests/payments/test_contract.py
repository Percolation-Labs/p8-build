"""Contract tests for Payments. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakePayments, FakeStore, FixedClock, ListLog
from shop.payments.interface import PaymentError
from tests.util import KINDS, real


class Maker:
    def __init__(self, kind):
        self.kind = kind
        self.build = None if kind == "fake" else real("payments")

    def __call__(self, store=None, clock=None):
        clock = clock or FixedClock(1000.0)
        return FakePayments(clock) if self.kind == "fake" else self.build(store or FakeStore(), clock, ListLog())


@pytest.fixture(params=KINDS)
def make(request):
    return Maker(request.param)


def test_charge_creates_a_payment(make):
    """PAY-1: charge creates a charged payment, stamped by the clock, and rejects a non-positive amount."""
    p = make(clock=FixedClock(42.5)).charge("o1", 900)
    assert (p.id, p.order_id, p.amount, p.status, p.charged_at) == ("pay-o1", "o1", 900, "charged", 42.5)
    with pytest.raises(PaymentError):
        make().charge("o2", 0)


def test_an_order_is_charged_once(make):
    """PAY-2: charging the same order again returns the first payment."""
    pay = make()
    first = pay.charge("o1", 900)
    assert pay.charge("o1", 5000) == first


def test_refund(make):
    """PAY-3: refund sets status to refunded, is safe to repeat, and rejects an unknown id."""
    pay = make()
    pay.charge("o1", 900)
    r = pay.refund("pay-o1")
    assert (r.status, r.amount) == ("refunded", 900)
    assert pay.refund("pay-o1") == r
    with pytest.raises(PaymentError):
        pay.refund("pay-missing")


def test_payments_persist_in_the_store(make):
    """PAY-5: a second Payments built on the same store sees the same payments."""
    if make.kind == "fake":
        pytest.skip("fakes do not persist")
    store = FakeStore()
    p = make(store).charge("o1", 900)
    assert make(store).status("pay-o1") == p
    assert set(store.tables) == {"payments"}

def test_payments_reports_what_it_did():
    """ASP-2: charge and refund each write to the log they were given."""
    log = ListLog()
    pay = real("payments")(FakeStore(), FixedClock(), log)
    for act in [lambda: pay.charge("o1", 900), lambda: pay.refund("pay-o1")]:
        before = len(log.events)
        act()
        assert len(log.events) > before
