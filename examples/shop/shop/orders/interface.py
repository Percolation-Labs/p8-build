"""Orders contract. Owns the table "orders".

Implementation: shop/orders/_impl/__init__.py must expose

    def build(store: Store, stock: Stock, payments: Payments, clock: Clock, log: Log) -> Orders
"""
from dataclasses import dataclass
from typing import Protocol


@dataclass(frozen=True)
class Line:
    sku: str
    qty: int
    price: int


@dataclass(frozen=True)
class Order:
    id: str
    lines: tuple[Line, ...]
    total: int
    status: str  # "placed" or "cancelled"
    payment_id: str | None


class OrderError(Exception):
    pass


class Orders(Protocol):
    def place(self, order_id: str, lines: list[Line]) -> Order:
        """Reserve every line, charge the total (sum of qty * price) and return the placed order.
        If a line cannot be reserved: release the lines already reserved, charge nothing, raise OrderError.
        A line whose quantity stock rejects (not positive) is a line that cannot be reserved.
        If the charge fails (PaymentError): release every line, keep no order, raise OrderError.
        An empty order or an id already used raises OrderError and reserves nothing."""
        ...

    def cancel(self, order_id: str) -> Order:
        """Release every line and refund the payment. Cancelling again changes nothing more.
        Unknown id raises OrderError."""
        ...

    def get(self, order_id: str) -> Order | None:
        ...
