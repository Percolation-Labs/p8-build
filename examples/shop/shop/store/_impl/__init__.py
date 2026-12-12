"""Store on sqlite3. Rows are kept as JSON text keyed by (table, key)."""
import json
import sqlite3
import threading
from typing import Any

Row = dict[str, Any]


class _SqliteStore:
    def __init__(self, path: str) -> None:
        self._db = sqlite3.connect(path, check_same_thread=False)
        self._lock = threading.RLock()
        with self._lock, self._db:
            self._db.execute(
                "CREATE TABLE IF NOT EXISTS rows ("
                " tbl TEXT NOT NULL,"
                " key TEXT NOT NULL,"
                " body TEXT NOT NULL,"
                " PRIMARY KEY (tbl, key)"
                ") WITHOUT ROWID"
            )

    def put(self, table: str, key: str, row: Row) -> None:
        body = json.dumps(row)
        with self._lock, self._db:
            self._db.execute(
                "INSERT OR REPLACE INTO rows (tbl, key, body) VALUES (?, ?, ?)",
                (table, key, body),
            )

    def get(self, table: str, key: str) -> Row | None:
        with self._lock:
            found = self._db.execute(
                "SELECT body FROM rows WHERE tbl = ? AND key = ?", (table, key)
            ).fetchone()
        return None if found is None else json.loads(found[0])

    def all(self, table: str) -> list[Row]:
        with self._lock:
            found = self._db.execute(
                "SELECT body FROM rows WHERE tbl = ? ORDER BY key", (table,)
            ).fetchall()
        return [json.loads(body) for (body,) in found]

    def delete(self, table: str, key: str) -> bool:
        with self._lock, self._db:
            cur = self._db.execute(
                "DELETE FROM rows WHERE tbl = ? AND key = ?", (table, key)
            )
            return cur.rowcount > 0


def build(path: str = ":memory:") -> _SqliteStore:
    return _SqliteStore(path)
