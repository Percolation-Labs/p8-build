"""Contract tests for the API. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeMoney, FakeOrders, FakePayments, FakeStock, ListLog
from tests.util import await_contract, real, takes


class FakeApiNotNeeded:
    """Nothing consumes the API inside the system, so it has no fake. Only the real one is tested."""


def build_api(log):
    """The API built to the money contract, or to the contract before it while the real API is being rebuilt."""
    build = real("api")
    stock, payments = FakeStock(), FakePayments()
    deps = [FakeOrders(stock, payments), stock, payments, log]
    return build(*deps, FakeMoney()) if takes(build, "money") else build(*deps)


@pytest.fixture
def api():
    return build_api(ListLog())


@pytest.fixture
def priced(api):
    """The API for the tests that send or read a price: pending until the real API takes money."""
    await_contract(real("api"), "money")
    return api


ORDER = {"id": "o1", "lines": [{"sku": "tea", "qty": 2, "price": "3.00"}]}


def test_stock_routes(api):
    """API-1: stock can be received and read."""
    assert api.handle("POST", "/stock", {"sku": "tea", "qty": 5}) == (200, {"sku": "tea", "on_hand": 5, "reserved": 0})
    assert api.handle("GET", "/stock/tea") == (200, {"sku": "tea", "on_hand": 5, "reserved": 0})
    assert api.handle("GET", "/stock/nope") == (200, {"sku": "nope", "on_hand": 0, "reserved": 0})


def test_place_order(priced):
    api = priced
    """API-2: a placed order is 201 and a refused order is 409."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    status, body = api.handle("POST", "/orders", ORDER)
    assert status == 201
    assert body == {"id": "o1", "lines": ORDER["lines"], "total": "6.00", "status": "placed", "payment_id": "pay-o1"}
    status, body = api.handle("POST", "/orders", {"id": "o2", "lines": [{"sku": "tea", "qty": 9, "price": "3.00"}]})
    assert status == 409 and set(body) == {"error"}


def test_read_and_cancel_order(priced):
    api = priced
    """API-3: an order can be read and cancelled, and an unknown order is 404."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    api.handle("POST", "/orders", ORDER)
    assert api.handle("GET", "/orders/o1")[0] == 200
    status, body = api.handle("POST", "/orders/o1/cancel")
    assert (status, body["status"]) == (200, "cancelled")
    assert api.handle("GET", "/stock/tea")[1]["reserved"] == 0
    assert api.handle("GET", "/orders/nope")[0] == 404
    assert api.handle("POST", "/orders/nope/cancel")[0] == 404


def test_payment_route(priced):
    api = priced
    """API-4: a payment can be read and an unknown payment is 404."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    api.handle("POST", "/orders", ORDER)
    assert api.handle("GET", "/payments/pay-o1") == (200, {"id": "pay-o1", "order_id": "o1", "amount": "6.00", "status": "charged"})
    assert api.handle("GET", "/payments/nope")[0] == 404


def test_bad_requests(api):
    """API-5: an unknown route is 404 and a bad body is 400.
    API-6: an order line whose quantity is not positive is 400, and nothing is reserved or charged.
    API-7: a price crosses the API as text with two decimals; a malformed price or a number is 400, nothing reserved or charged."""
    assert api.handle("GET", "/nothing")[0] == 404
    assert api.handle("DELETE", "/stock/tea")[0] == 404
    for path in ["/stock/", "stock/tea", ""]:
        status, out = api.handle("GET", path)
        assert status == 404 and set(out) == {"error"}
    for body in [None, {"sku": "tea"}, {"sku": "tea", "qty": 0}, {"sku": "tea", "qty": "5"}, {"sku": 7, "qty": 5}]:
        status, out = api.handle("POST", "/stock", body)
        assert status == 400 and set(out) == {"error"}
    assert api.handle("POST", "/orders", {"id": "o9"})[0] == 400
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    await_contract(real("api"), "money")
    bad = [(0, "3.00"), (-1, "3.00")] + [(1, p) for p in ["12.5.0", "abc", "-1.00", "1.234", "", 300, 3.0]]
    for qty, price in bad:
        status, out = api.handle("POST", "/orders", {"id": "o9", "lines": [{"sku": "tea", "qty": qty, "price": price}]})
        assert status == 400 and set(out) == {"error"}
    assert api.handle("GET", "/stock/tea")[1]["reserved"] == 0
    assert api.handle("GET", "/payments/pay-o9")[0] == 404

def test_api_reports_what_it_did():
    """ASP-2: every request writes to the log it was given."""
    log = ListLog()
    api = build_api(log)
    for call in [("GET", "/stock/tea", None), ("GET", "/nothing", None)]:
        before = len(log.events)
        api.handle(*call)
        assert len(log.events) > before
