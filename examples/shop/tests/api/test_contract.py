"""Contract tests for the API. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeOrders, FakePayments, FakeStock, ListLog
from tests.util import KINDS, real


class FakeApiNotNeeded:
    """Nothing consumes the API inside the system, so it has no fake. Only the real one is tested."""


@pytest.fixture
def api():
    build = real("api")
    stock, payments = FakeStock(), FakePayments()
    return build(FakeOrders(stock, payments), stock, payments, ListLog())


ORDER = {"id": "o1", "lines": [{"sku": "tea", "qty": 2, "price": 300}]}


def test_stock_routes(api):
    """API-1: stock can be received and read."""
    assert api.handle("POST", "/stock", {"sku": "tea", "qty": 5}) == (200, {"sku": "tea", "on_hand": 5, "reserved": 0})
    assert api.handle("GET", "/stock/tea") == (200, {"sku": "tea", "on_hand": 5, "reserved": 0})
    assert api.handle("GET", "/stock/nope") == (200, {"sku": "nope", "on_hand": 0, "reserved": 0})


def test_place_order(api):
    """API-2: a placed order is 201 and a refused order is 409."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    status, body = api.handle("POST", "/orders", ORDER)
    assert status == 201
    assert body == {"id": "o1", "lines": ORDER["lines"], "total": 600, "status": "placed", "payment_id": "pay-o1"}
    status, body = api.handle("POST", "/orders", {"id": "o2", "lines": [{"sku": "tea", "qty": 9, "price": 300}]})
    assert status == 409 and set(body) == {"error"}


def test_read_and_cancel_order(api):
    """API-3: an order can be read and cancelled, and an unknown order is 404."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    api.handle("POST", "/orders", ORDER)
    assert api.handle("GET", "/orders/o1")[0] == 200
    status, body = api.handle("POST", "/orders/o1/cancel")
    assert (status, body["status"]) == (200, "cancelled")
    assert api.handle("GET", "/stock/tea")[1]["reserved"] == 0
    assert api.handle("GET", "/orders/nope")[0] == 404
    assert api.handle("POST", "/orders/nope/cancel")[0] == 404


def test_payment_route(api):
    """API-4: a payment can be read and an unknown payment is 404."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    api.handle("POST", "/orders", ORDER)
    assert api.handle("GET", "/payments/pay-o1") == (200, {"id": "pay-o1", "order_id": "o1", "amount": 600, "status": "charged"})
    assert api.handle("GET", "/payments/nope")[0] == 404


def test_bad_requests(api):
    """API-5: an unknown route is 404 and a bad body is 400.
    API-6: an order line whose quantity is not positive is 400, and nothing is reserved or charged."""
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
    for qty in [0, -1]:
        status, out = api.handle("POST", "/orders", {"id": "o9", "lines": [{"sku": "tea", "qty": qty, "price": 300}]})
        assert status == 400 and set(out) == {"error"}
    assert api.handle("GET", "/stock/tea")[1]["reserved"] == 0
    assert api.handle("GET", "/payments/pay-o9")[0] == 404

def test_api_reports_what_it_did():
    """ASP-2: every request writes to the log it was given."""
    log, stock, payments = ListLog(), FakeStock(), FakePayments()
    api = real("api")(FakeOrders(stock, payments), stock, payments, log)
    for call in [("GET", "/stock/tea", None), ("GET", "/nothing", None)]:
        before = len(log.events)
        api.handle(*call)
        assert len(log.events) > before
