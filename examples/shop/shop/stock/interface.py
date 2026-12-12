"""Stock contract. Owns the table "stock".

Implementation: shop/stock/_impl/__init__.py must expose

    def build(store: Store, log: Log) -> Stock
"""
from dataclasses import dataclass
from typing import Protocol


@dataclass(frozen=True)
class Level:
    sku: str
    on_hand: int
    reserved: int

    @property
    def available(self) -> int:
        return self.on_hand - self.reserved


class OutOfStock(Exception):
    pass


class Stock(Protocol):
    def receive(self, sku: str, qty: int) -> Level:
        """Add qty to on_hand. qty must be positive, else ValueError."""
        ...

    def level(self, sku: str) -> Level:
        """Current level. An unknown sku has zero on hand and zero reserved."""
        ...

    def reserve(self, sku: str, qty: int) -> Level:
        """Raise reserved by qty. Raises OutOfStock, changing nothing, if qty exceeds available.
        qty must be positive, else ValueError and nothing changes."""
        ...

    def release(self, sku: str, qty: int) -> Level:
        """Lower reserved by qty, never below zero. qty must be positive, else ValueError and nothing changes."""
        ...
