"""Money contract. Data tier utility. The one place that does arithmetic on amounts and reads or writes them as text.

Implementation: shop/money/_impl/__init__.py must expose

    def build() -> Money

An amount is a plain int of whole pence, never negative. There are no floats anywhere: not taken, not returned.
Money is passed in to the modules that use it (orders, api), like every other dependency.
"""
from typing import Protocol


class Money(Protocol):
    def add(self, a: int, b: int) -> int:
        """The sum of two amounts, in pence.
        ValueError if either is negative or not an int (a float or a bool is not an int)."""
        ...

    def times(self, amount: int, qty: int) -> int:
        """The amount taken qty times, in pence.
        ValueError if either is negative or not an int (a float or a bool is not an int)."""
        ...

    def parse(self, text: str) -> int:
        """Pence from text like "12.50": digits 0-9, then optionally "." and one or two decimals. "12" is 1200, "12.5" is 1250.
        ValueError on anything else: a sign, a third decimal, a second ".", no digits, spaces, or a value that is not a str."""
        ...

    def format(self, pence: int) -> str:
        """Text with exactly two decimals: 1250 is "12.50", 5 is "0.05". parse(format(p)) == p.
        ValueError if pence is negative or not an int (a float or a bool is not an int)."""
        ...
