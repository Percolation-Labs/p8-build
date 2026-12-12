"""Fakes made from the contracts. In memory, no persistence. Tests and other lanes build against these."""
import copy
from typing import Any

from shop.orders.interface import Line, Order, OrderError
from shop.payments.interface import Payment, PaymentError
from shop.stock.interface import Level, OutOfStock


class FixedClock:
    def __init__(self, t: float = 1000.0) -> None:
        self.t = t

    def now(self) -> float:
        return self.t


class ListLog:
    def __init__(self) -> None:
        self.events: list[tuple[str, dict[str, Any]]] = []

    def event(self, name: str, **fields: Any) -> None:
        self.events.append((name, fields))


class FakeStore:
    def __init__(self) -> None:
        self.tables: dict[str, dict[str, dict]] = {}

    def put(self, table, key, row):
        self.tables.setdefault(table, {})[key] = copy.deepcopy(row)

    def get(self, table, key):
        row = self.tables.get(table, {}).get(key)
        return copy.deepcopy(row) if row is not None else None

    def all(self, table):
        t = self.tables.get(table, {})
        return [copy.deepcopy(t[k]) for k in sorted(t)]

    def delete(self, table, key):
        return self.tables.get(table, {}).pop(key, None) is not None


class FakeStock:
    def __init__(self) -> None:
        self.on_hand: dict[str, int] = {}
        self.reserved: dict[str, int] = {}

    def level(self, sku):
        return Level(sku, self.on_hand.get(sku, 0), self.reserved.get(sku, 0))

    @staticmethod
    def _positive(qty):
        if qty <= 0:
            raise ValueError("qty must be positive")

    def receive(self, sku, qty):
        self._positive(qty)
        self.on_hand[sku] = self.on_hand.get(sku, 0) + qty
        return self.level(sku)

    def reserve(self, sku, qty):
        self._positive(qty)
        if qty > self.level(sku).available:
            raise OutOfStock(sku)
        self.reserved[sku] = self.reserved.get(sku, 0) + qty
        return self.level(sku)

    def release(self, sku, qty):
        self._positive(qty)
        self.reserved[sku] = max(0, self.reserved.get(sku, 0) - qty)
        return self.level(sku)


class FakePayments:
    def __init__(self, clock=None) -> None:
        self.clock = clock or FixedClock()
        self.by_id: dict[str, Payment] = {}

    def charge(self, order_id, amount):
        pid = "pay-" + order_id
        if pid in self.by_id:
            return self.by_id[pid]
        if amount <= 0:
            raise PaymentError("amount must be positive")
        self.by_id[pid] = Payment(pid, order_id, amount, "charged", self.clock.now())
        return self.by_id[pid]

    def refund(self, payment_id):
        p = self.by_id.get(payment_id)
        if p is None:
            raise PaymentError("unknown payment " + payment_id)
        self.by_id[payment_id] = Payment(p.id, p.order_id, p.amount, "refunded", p.charged_at)
        return self.by_id[payment_id]

    def status(self, payment_id):
        return self.by_id.get(payment_id)


class FakeOrders:
    def __init__(self, stock=None, payments=None) -> None:
        self.stock = stock or FakeStock()
        self.payments = payments or FakePayments()
        self.by_id: dict[str, Order] = {}

    def get(self, order_id):
        return self.by_id.get(order_id)

    def _release(self, lines):
        for line in lines:
            self.stock.release(line.sku, line.qty)

    def place(self, order_id, lines):
        if not lines:
            raise OrderError("an order needs at least one line")
        if order_id in self.by_id:
            raise OrderError("order id already used")
        done: list[Line] = []
        try:
            for line in lines:
                self.stock.reserve(line.sku, line.qty)
                done.append(line)
        except (OutOfStock, ValueError) as e:
            self._release(done)
            raise OrderError("cannot reserve: %s" % e)
        total = sum(l.qty * l.price for l in lines)
        try:
            payment = self.payments.charge(order_id, total)
        except PaymentError as e:
            self._release(done)
            raise OrderError("cannot charge: %s" % e)
        self.by_id[order_id] = Order(order_id, tuple(lines), total, "placed", payment.id)
        return self.by_id[order_id]

    def total(self, order_id):
        o = self.by_id.get(order_id)
        if o is None:
            raise OrderError("unknown order " + order_id)
        return sum(l.qty * l.price for l in o.lines)

    def cancel(self, order_id):
        o = self.by_id.get(order_id)
        if o is None:
            raise OrderError("unknown order " + order_id)
        if o.status == "cancelled":
            return o
        self._release(o.lines)
        if o.payment_id:
            self.payments.refund(o.payment_id)
        self.by_id[order_id] = Order(o.id, o.lines, o.total, "cancelled", o.payment_id)
        return self.by_id[order_id]


class FakeMoney:
    @staticmethod
    def _pence(*values):
        for v in values:
            if type(v) is not int or v < 0:
                raise ValueError("not a whole, non-negative amount: %r" % (v,))

    def add(self, a, b):
        self._pence(a, b)
        return a + b

    def times(self, amount, qty):
        self._pence(amount, qty)
        return amount * qty

    def parse(self, text):
        ok = isinstance(text, str) and text.isascii() and text.replace(".", "", 1).isdigit() and "\n" not in text
        whole, _, cents = text.partition(".") if ok else ("", "", "")
        if not whole or ("." in text and len(cents) not in (1, 2)):
            raise ValueError("not a price: %r" % (text,))
        return int(whole) * 100 + int(cents.ljust(2, "0") or 0)

    def format(self, pence):
        self._pence(pence)
        return "%d.%02d" % divmod(pence, 100)
