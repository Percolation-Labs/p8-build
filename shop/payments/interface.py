"""Payments contract. Owns the table "payments".

Implementation: shop/payments/_impl/__init__.py must expose

    def build(store: Store, clock: Clock, log: Log) -> Payments
"""
from dataclasses import dataclass
from typing import Protocol


@dataclass(frozen=True)
class Payment:
    id: str
    order_id: str
    amount: int
    status: str  # "charged" or "refunded"
    charged_at: float


class PaymentError(Exception):
    pass


class Payments(Protocol):
    def charge(self, order_id: str, amount: int) -> Payment:
        """Charge an order once. The id is "pay-<order_id>". amount must be positive, else PaymentError.
        Charging the same order again returns the first payment unchanged."""
        ...

    def refund(self, payment_id: str) -> Payment:
        """Set status to "refunded". Refunding again returns the same payment. Unknown id raises PaymentError."""
        ...

    def status(self, payment_id: str) -> Payment | None:
        ...
