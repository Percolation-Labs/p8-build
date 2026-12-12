"""Acceptance tests. Top depth. All real parts wired together through shop.app."""
import pytest


@pytest.fixture
def api(tmp_path):
    try:
        from shop.app import build_app
        return build_app(str(tmp_path / "shop.db"))
    except ModuleNotFoundError as e:
        pytest.skip("not every part is built yet: %s" % e.name)


def test_an_order_moves_stock_and_money(api):
    """ACC-1: placing an order reserves stock and charges the customer through every tier; prices and totals cross the API as text (API-7)."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    status, order = api.handle("POST", "/orders", {"id": "o1", "lines": [{"sku": "tea", "qty": 2, "price": "3.00"}]})
    assert (status, order["total"], order["status"]) == (201, "6.00", "placed")
    assert api.handle("GET", "/stock/tea")[1] == {"sku": "tea", "on_hand": 5, "reserved": 2}
    assert api.handle("GET", "/payments/pay-o1")[1]["status"] == "charged"


def test_a_cancelled_order_gives_everything_back(api):
    """ACC-2: cancelling an order releases the stock and refunds the payment."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    api.handle("POST", "/orders", {"id": "o1", "lines": [{"sku": "tea", "qty": 2, "price": "3.00"}]})
    assert api.handle("POST", "/orders/o1/cancel")[1]["status"] == "cancelled"
    assert api.handle("GET", "/stock/tea")[1]["reserved"] == 0
    assert api.handle("GET", "/payments/pay-o1")[1]["status"] == "refunded"


def test_an_oversold_order_is_refused_cleanly(api):
    """ACC-3: an order for more than is available is refused and leaves no trace."""
    api.handle("POST", "/stock", {"sku": "tea", "qty": 1})
    assert api.handle("POST", "/orders", {"id": "o1", "lines": [{"sku": "tea", "qty": 2, "price": "3.00"}]})[0] == 409
    assert api.handle("GET", "/stock/tea")[1]["reserved"] == 0
    assert api.handle("GET", "/orders/o1")[0] == 404


def test_state_survives_a_restart(tmp_path):
    """ACC-4: orders, stock and payments are still there when the app is built again on the same database."""
    try:
        from shop.app import build_app
        path = str(tmp_path / "shop.db")
        a = build_app(path)
    except ModuleNotFoundError as e:
        pytest.skip("not every part is built yet: %s" % e.name)
    a.handle("POST", "/stock", {"sku": "tea", "qty": 5})
    a.handle("POST", "/orders", {"id": "o1", "lines": [{"sku": "tea", "qty": 2, "price": "3.00"}]})
    b = build_app(path)
    assert b.handle("GET", "/orders/o1")[0] == 200
    assert b.handle("GET", "/stock/tea")[1]["reserved"] == 2
    assert b.handle("GET", "/payments/pay-o1")[1]["status"] == "charged"
