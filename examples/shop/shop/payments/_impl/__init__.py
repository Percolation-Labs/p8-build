"""Payments implementation. Persists every payment in the store table "payments"."""
from dataclasses import asdict

from shop.aspects.interface import Clock, Log
from shop.payments.interface import Payment, PaymentError, Payments
from shop.store.interface import Store

TABLE = "payments"


class _Payments:
    def __init__(self, store: Store, clock: Clock, log: Log) -> None:
        self._store = store
        self._clock = clock
        self._log = log

    def _load(self, payment_id: str) -> Payment | None:
        row = self._store.get(TABLE, payment_id)
        return Payment(**row) if row is not None else None

    def _save(self, payment: Payment) -> None:
        self._store.put(TABLE, payment.id, asdict(payment))

    def charge(self, order_id: str, amount: int) -> Payment:
        payment_id = "pay-" + order_id
        existing = self._load(payment_id)
        if existing is not None:
            # An order is charged once; a repeat returns the first payment, as the fake does.
            return existing
        if isinstance(amount, bool) or not isinstance(amount, int) or amount <= 0:
            raise PaymentError("amount must be a positive integer")
        payment = Payment(payment_id, order_id, amount, "charged", self._clock.now())
        self._save(payment)
        self._log.event("payment.charged", payment_id=payment_id, order_id=order_id, amount=amount)
        return payment

    def refund(self, payment_id: str) -> Payment:
        payment = self._load(payment_id)
        if payment is None:
            raise PaymentError("unknown payment: %s" % payment_id)
        if payment.status == "refunded":
            return payment
        refunded = Payment(payment.id, payment.order_id, payment.amount, "refunded", payment.charged_at)
        self._save(refunded)
        self._log.event("payment.refunded", payment_id=payment_id, order_id=payment.order_id, amount=payment.amount)
        return refunded

    def status(self, payment_id: str) -> Payment | None:
        return self._load(payment_id)


def build(store: Store, clock: Clock, log: Log) -> Payments:
    return _Payments(store, clock, log)
