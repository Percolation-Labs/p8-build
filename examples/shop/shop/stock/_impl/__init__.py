"""Stock implementation. Levels live in the store table "stock", one row per sku."""
from shop.aspects.interface import Log
from shop.stock.interface import Level, OutOfStock, Stock
from shop.store.interface import Store

TABLE = "stock"


class _Stock:
    def __init__(self, store: Store, log: Log) -> None:
        self._store = store
        self._log = log

    def level(self, sku: str) -> Level:
        row = self._store.get(TABLE, sku)
        if row is None:
            return Level(sku, 0, 0)
        return Level(sku, int(row["on_hand"]), int(row["reserved"]))

    def _save(self, level: Level) -> Level:
        self._store.put(
            TABLE,
            level.sku,
            {"sku": level.sku, "on_hand": level.on_hand, "reserved": level.reserved},
        )
        return level

    @staticmethod
    def _check_qty(qty: int) -> None:
        if isinstance(qty, bool) or not isinstance(qty, int) or qty <= 0:
            raise ValueError(f"qty must be a positive integer, got {qty!r}")

    def receive(self, sku: str, qty: int) -> Level:
        self._check_qty(qty)
        cur = self.level(sku)
        new = self._save(Level(sku, cur.on_hand + qty, cur.reserved))
        self._log.event("stock.received", sku=sku, qty=qty, on_hand=new.on_hand)
        return new

    def reserve(self, sku: str, qty: int) -> Level:
        self._check_qty(qty)
        cur = self.level(sku)
        if qty > cur.available:
            self._log.event("stock.out_of_stock", sku=sku, qty=qty, available=cur.available)
            raise OutOfStock(f"{sku}: wanted {qty}, available {cur.available}")
        new = self._save(Level(sku, cur.on_hand, cur.reserved + qty))
        self._log.event("stock.reserved", sku=sku, qty=qty, reserved=new.reserved)
        return new

    def release(self, sku: str, qty: int) -> Level:
        self._check_qty(qty)
        cur = self.level(sku)
        freed = min(qty, cur.reserved)
        if freed == 0:
            return cur
        new = self._save(Level(sku, cur.on_hand, cur.reserved - freed))
        self._log.event("stock.released", sku=sku, qty=freed, reserved=new.reserved)
        return new


def build(store: Store, log: Log) -> Stock:
    return _Stock(store, log)
