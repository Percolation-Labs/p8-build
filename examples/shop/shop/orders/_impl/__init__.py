"""Orders implementation. Touches only the table "orders"; stock and payments are reached through their contracts."""
from shop.aspects.interface import Clock, Log
from shop.money.interface import Money
from shop.orders.interface import Line, Order, OrderError, Orders
from shop.payments.interface import PaymentError, Payments
from shop.stock.interface import OutOfStock, Stock
from shop.store.interface import Row, Store

TABLE = "orders"


def _to_row(order: Order, placed_at: float, cancelled_at: float | None) -> Row:
    return {
        "id": order.id,
        "lines": [{"sku": l.sku, "qty": l.qty, "price": l.price} for l in order.lines],
        "total": order.total,
        "status": order.status,
        "payment_id": order.payment_id,
        "placed_at": placed_at,
        "cancelled_at": cancelled_at,
    }


def _from_row(row: Row) -> Order:
    return Order(
        id=row["id"],
        lines=tuple(Line(l["sku"], l["qty"], l["price"]) for l in row["lines"]),
        total=row["total"],
        status=row["status"],
        payment_id=row["payment_id"],
    )


class _Orders:
    def __init__(self, store: Store, stock: Stock, payments: Payments, clock: Clock, log: Log, money: Money) -> None:
        self._store, self._stock, self._payments, self._clock, self._log = store, stock, payments, clock, log
        self._money = money

    def _release(self, lines: tuple[Line, ...]) -> None:
        for line in lines:
            self._stock.release(line.sku, line.qty)

    def place(self, order_id: str, lines: list[Line]) -> Order:
        lines = tuple(lines)
        if not lines:
            self._log.event("order.refused", order_id=order_id, reason="empty")
            raise OrderError(f"order {order_id} has no lines")
        if self._store.get(TABLE, order_id) is not None:
            self._log.event("order.refused", order_id=order_id, reason="duplicate")
            raise OrderError(f"order id {order_id} already used")

        try:
            total = self._sum(lines)
        except ValueError as e:
            self._log.event("order.refused", order_id=order_id, reason="price")
            raise OrderError(f"order {order_id} has a line with a bad price") from e

        reserved: list[Line] = []
        try:
            for line in lines:
                self._stock.reserve(line.sku, line.qty)
                reserved.append(line)
        except (OutOfStock, ValueError) as e:
            self._release(reserved)
            self._log.event("order.refused", order_id=order_id, reason="stock", sku=line.sku)
            raise OrderError(f"cannot reserve {line.qty} of {line.sku} for order {order_id}") from e

        try:
            payment = self._payments.charge(order_id, total)
        except PaymentError as e:
            self._release(reserved)
            self._log.event("order.refused", order_id=order_id, reason="payment")
            raise OrderError(f"cannot charge {total} for order {order_id}") from e

        order = Order(order_id, lines, total, "placed", payment.id)
        self._store.put(TABLE, order_id, _to_row(order, self._clock.now(), None))
        self._log.event("order.placed", order_id=order_id, total=total, payment_id=payment.id)
        return order

    def cancel(self, order_id: str) -> Order:
        row = self._store.get(TABLE, order_id)
        if row is None:
            raise OrderError(f"unknown order {order_id}")
        order = _from_row(row)
        if order.status == "cancelled":
            return order
        # Refund first: if it fails nothing has changed and cancel can be retried.
        if order.payment_id is not None:
            try:
                self._payments.refund(order.payment_id)
            except PaymentError as e:
                raise OrderError(f"cannot refund {order.payment_id} for order {order_id}") from e
        self._release(order.lines)
        cancelled = Order(order.id, order.lines, order.total, "cancelled", order.payment_id)
        self._store.put(TABLE, order_id, _to_row(cancelled, row.get("placed_at"), self._clock.now()))
        self._log.event("order.cancelled", order_id=order_id, payment_id=order.payment_id)
        return cancelled

    def _sum(self, lines: tuple[Line, ...]) -> int:
        total = 0
        for line in lines:
            total = self._money.add(total, self._money.times(line.price, line.qty))
        return total

    def total(self, order_id: str) -> int:
        order = self.get(order_id)
        if order is None:
            raise OrderError(f"unknown order {order_id}")
        return self._sum(order.lines)

    def get(self, order_id: str) -> Order | None:
        row = self._store.get(TABLE, order_id)
        return None if row is None else _from_row(row)


def build(store: Store, stock: Stock, payments: Payments, clock: Clock, log: Log, money: Money) -> Orders:
    return _Orders(store, stock, payments, clock, log, money)
