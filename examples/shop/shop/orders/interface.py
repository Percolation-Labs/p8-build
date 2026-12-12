"""Orders contract. Owns the table "orders".

Implementation: shop/orders/_impl/__init__.py must expose

    def build(store: Store, stock: Stock, payments: Payments, clock: Clock, log: Log, money: Money) -> Orders

Amounts are whole pence (see shop/money/interface.py). Orders does its arithmetic on amounts through money.
"""
from dataclasses import dataclass
from typing import Protocol


@dataclass(frozen=True)
class Line:
    sku: str
    qty: int
    price: int  # unit price in pence, not negative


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
        An empty order or an id already used raises OrderError and reserves nothing.
        A line whose price money rejects (negative, not an int) raises OrderError and reserves nothing."""
        ...

    def cancel(self, order_id: str) -> Order:
        """Release every line and refund the payment. Cancelling again changes nothing more.
        Unknown id raises OrderError."""
        ...

    def get(self, order_id: str) -> Order | None:
        ...

    def total(self, order_id: str) -> int:
        """The sum of price * qty over the order's lines, in pence. It is the same after the order is cancelled.
        Unknown id raises OrderError."""
        ...
