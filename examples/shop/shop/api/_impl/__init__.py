"""The request handler: the single door from outside into the shop.

Standard library only. Dependencies are passed in to build(); nothing here
constructs or imports another module's implementation.
"""
from typing import Any

from shop.orders.interface import Line, Order, OrderError
from shop.payments.interface import Payment
from shop.stock.interface import Level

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


def _level(level: Level) -> dict[str, Any]:
    return {"sku": level.sku, "on_hand": level.on_hand, "reserved": level.reserved}


def _order(order: Order) -> dict[str, Any]:
    return {
        "id": order.id,
        "lines": [{"sku": l.sku, "qty": l.qty, "price": l.price} for l in order.lines],
        "total": order.total,
        "status": order.status,
        "payment_id": order.payment_id,
    }


def _payment(payment: Payment) -> dict[str, Any]:
    return {
        "id": payment.id,
        "order_id": payment.order_id,
        "amount": payment.amount,
        "status": payment.status,
    }


class _Api:
    def __init__(self, orders, stock, payments, log):
        self._orders = orders
        self._stock = stock
        self._payments = payments
        self._log = log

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
        head, rest = parts[0], parts[1:]

        if head == "stock":
            if method == "POST" and not rest:
                return self._receive(body)
            if method == "GET" and len(rest) == 1:
                return 200, _level(self._stock.level(rest[0]))
        elif head == "orders":
            if method == "POST" and not rest:
                return self._place(body)
            if method == "GET" and len(rest) == 1:
                order = self._orders.get(rest[0])
                if order is None:
                    return _error(404, f"no such order: {rest[0]}")
                return 200, _order(order)
            if method == "POST" and len(rest) == 2 and rest[1] == "cancel":
                return self._cancel(rest[0])
        elif head == "payments":
            if method == "GET" and len(rest) == 1:
                payment = self._payments.status(rest[0])
                if payment is None:
                    return _error(404, f"no such payment: {rest[0]}")
                return 200, _payment(payment)
        return _error(404, "no such route")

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
        lines = [
            Line(sku=_field(l, "sku", str), qty=_field(l, "qty", int), price=_field(l, "price", int))
            for l in raw
        ]
        try:
            order = self._orders.place(order_id, lines)
        except OrderError as exc:
            return _error(409, str(exc) or "order refused")
        return 201, _order(order)

    def _cancel(self, order_id: str) -> Response:
        if self._orders.get(order_id) is None:
            return _error(404, f"no such order: {order_id}")
        try:
            order = self._orders.cancel(order_id)
        except OrderError as exc:
            return _error(404, str(exc) or f"no such order: {order_id}")
        return 200, _order(order)


def build(orders, stock, payments, log) -> _Api:
    return _Api(orders, stock, payments, log)
