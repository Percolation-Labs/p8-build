"""Store contract. Data tier. The single door to the database.

Implementation: shop/store/_impl/__init__.py must expose

    def build(path: str = ":memory:") -> Store

backed by sqlite3 from the standard library. Rows are JSON-serialisable dicts.
Each domain module owns one table, named in .p8/schematic.json, and touches no other.
"""
from typing import Any, Protocol

Row = dict[str, Any]


class Store(Protocol):
    def put(self, table: str, key: str, row: Row) -> None:
        """Insert or replace the row at (table, key)."""
        ...

    def get(self, table: str, key: str) -> Row | None:
        """The last row put at (table, key), or None."""
        ...

    def all(self, table: str) -> list[Row]:
        """Every row in the table, ordered by key."""
        ...

    def delete(self, table: str, key: str) -> bool:
        """Remove the row. True if it existed."""
        ...
