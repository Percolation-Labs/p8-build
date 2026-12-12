"""Money on whole pence. Integers only."""
import re

from shop.money.interface import Money

_PRICE = re.compile(r"([0-9]+)(?:\.([0-9]{1,2}))?")


def _pence(*values: object) -> None:
    for v in values:
        if type(v) is not int or v < 0:
            raise ValueError("not a whole, non-negative amount: %r" % (v,))


class _Money:
    def add(self, a: int, b: int) -> int:
        _pence(a, b)
        return a + b

    def times(self, amount: int, qty: int) -> int:
        _pence(amount, qty)
        return amount * qty

    def parse(self, text: str) -> int:
        match = _PRICE.fullmatch(text) if isinstance(text, str) else None
        if match is None:
            raise ValueError("not a price: %r" % (text,))
        whole, decimals = match.group(1), match.group(2) or ""
        return int(whole) * 100 + int(decimals.ljust(2, "0"))

    def format(self, pence: int) -> str:
        _pence(pence)
        return "%d.%02d" % divmod(pence, 100)


def build() -> Money:
    return _Money()
