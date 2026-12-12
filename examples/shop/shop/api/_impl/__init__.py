"""The request handler: the single door from outside into the shop.

Standard library only. Dependencies are passed in to build(); nothing here
constructs or imports another module's implementation.
"""
from collections.abc import Callable
from typing import Any

from shop.api.interface import Api
from shop.aspects.interface import Log
from shop.money.interface import Money
from shop.orders.interface import Line, Order, OrderError, Orders
from shop.payments.interface import Payment, Payments
from shop.stock.interface import Level, Stock

Response = tuple[int, dict[str, Any]]


class _BadRequest(Exception):
    pass


def _error(status: int, message: str) -> Response:
    return status, {"error": message}


def _field(body: Any, name: str, kind: type) -> Any:
    if not isinstance(body, dict):
        raise _BadRequest("body must be an object")
    if name not in body:
        raise _BadRequest(f"missing field: {name}")
    value = body[name]
    # bool is an int in Python; it is never a valid quantity or price.
    if not isinstance(value, kind) or isinstance(value, bool):
        raise _BadRequest(f"field {name} must be {kind.__name__}")
    return value


def _line(body: Any, money: Money) -> Line:
    qty = _field(body, "qty", int)
    if qty <= 0:
        raise _BadRequest("field qty must be positive")
    try:
        price = money.parse(_field(body, "price", str))
    except ValueError:
        raise _BadRequest("field price must be text like 12.50") from None
    return Line(sku=_field(body, "sku", str), qty=qty, price=price)


def _level(level: Level) -> dict[str, Any]:
    return {"sku": level.sku, "on_hand": level.on_hand, "reserved": level.reserved}


def _order(order: Order, money: Money) -> dict[str, Any]:
    return {
        "id": order.id,
        "lines": [{"sku": l.sku, "qty": l.qty, "price": money.format(l.price)} for l in order.lines],
        "total": money.format(order.total),
        "status": order.status,
        "payment_id": order.payment_id,
    }


def _payment(payment: Payment, money: Money) -> dict[str, Any]:
    return {
        "id": payment.id,
        "order_id": payment.order_id,
        "amount": money.format(payment.amount),
        "status": payment.status,
    }


class _Api:
    def __init__(self, orders: Orders, stock: Stock, payments: Payments, log: Log, money: Money) -> None:
        self._orders = orders
        self._stock = stock
        self._payments = payments
        self._log = log
        self._money = money

    def handle(self, method: str, path: str, body: dict[str, Any] | None = None) -> Response:
        try:
            response = self._route(method, path, body)
        except _BadRequest as exc:
            response = _error(400, str(exc))
        self._log.event("api.request", method=method, path=path, status=response[0])
        return response

    def _route(self, method: str, path: str, body: Any) -> Response:
        parts = path.split("/")[1:] if path.startswith("/") else None
        if not parts or any(p == "" for p in parts):
            return _error(404, "no such route")
        # One row per route: method, path shape with * for an id, handler. The table is the routing.
        shape = tuple("*" if i == 1 else p for i, p in enumerate(parts))
        key = parts[1] if len(parts) > 1 else ""
        routes: dict[tuple[str, tuple[str, ...]], Callable[[], Response]] = {
            ("POST", ("stock",)): lambda: self._receive(body),
            ("GET", ("stock", "*")): lambda: (200, _level(self._stock.level(key))),
            ("POST", ("orders",)): lambda: self._place(body),
            ("GET", ("orders", "*")): lambda: self._get_order(key),
            ("POST", ("orders", "*", "cancel")): lambda: self._cancel(key),
            ("GET", ("payments", "*")): lambda: self._get_payment(key),
        }
        handler = routes.get((method, shape))
        return handler() if handler else _error(404, "no such route")

    def _get_order(self, order_id: str) -> Response:
        order = self._orders.get(order_id)
        return (200, _order(order, self._money)) if order else _error(404, f"no such order: {order_id}")

    def _get_payment(self, payment_id: str) -> Response:
        payment = self._payments.status(payment_id)
        return (200, _payment(payment, self._money)) if payment else _error(404, f"no such payment: {payment_id}")

    def _receive(self, body: Any) -> Response:
        sku = _field(body, "sku", str)
        qty = _field(body, "qty", int)
        try:
            level = self._stock.receive(sku, qty)
        except ValueError as exc:
            raise _BadRequest(str(exc) or "quantity rejected") from None
        return 200, _level(level)

    def _place(self, body: Any) -> Response:
        order_id = _field(body, "id", str)
        raw = _field(body, "lines", list)
        lines = [_line(l, self._money) for l in raw]
        try:
            order = self._orders.place(order_id, lines)
        except OrderError as exc:
            return _error(409, str(exc) or "order refused")
        return 201, _order(order, self._money)

    def _cancel(self, order_id: str) -> Response:
        if self._orders.get(order_id) is None:
            return _error(404, f"no such order: {order_id}")
        try:
            order = self._orders.cancel(order_id)
        except OrderError as exc:
            return _error(404, str(exc) or f"no such order: {order_id}")
        return 200, _order(order, self._money)


def build(orders: Orders, stock: Stock, payments: Payments, log: Log, money: Money) -> Api:
    return _Api(orders, stock, payments, log, money)
