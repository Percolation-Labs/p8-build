"""API contract. API tier. The single door from outside into the shop.

Implementation: shop/api/_impl/__init__.py must expose

    def build(orders: Orders, stock: Stock, payments: Payments, log: Log) -> Api

Routes. Every response is (status, json dict). Every error body is {"error": "<message>"}.

    POST /stock                body {"sku", "qty"}                       -> 200 level
    GET  /stock/<sku>                                                    -> 200 level
    POST /orders               body {"id", "lines": [{"sku","qty","price"}]} -> 201 order, 409 if refused
    GET  /orders/<id>                                                    -> 200 order, 404 if unknown
    POST /orders/<id>/cancel                                             -> 200 order, 404 if unknown
    GET  /payments/<id>                                                  -> 200 payment, 404 if unknown

    level   = {"sku", "on_hand", "reserved"}
    order   = {"id", "lines": [{"sku","qty","price"}], "total", "status", "payment_id"}
    payment = {"id", "order_id", "amount", "status"}

Any other route is 404. A body missing a required field, or a quantity that stock rejects, is 400.
That holds for POST /orders too: an order line whose qty is not positive is a bad body, 400, decided by the API
before orders is called, so nothing is reserved or charged. 409 is kept for an order that is well formed and refused.
"""
from typing import Any, Protocol


class Api(Protocol):
    def handle(self, method: str, path: str, body: dict[str, Any] | None = None) -> tuple[int, dict[str, Any]]:
        ...
