"""Contract tests for Store. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeStore
from tests.util import real


@pytest.fixture(params=["fake", "real"])
def store(request):
    return FakeStore() if request.param == "fake" else real("store")()


def test_get_returns_last_put(store):
    """STO-1: get returns the last row put, or None."""
    assert store.get("t", "a") is None
    store.put("t", "a", {"n": 1})
    store.put("t", "a", {"n": 2})
    assert store.get("t", "a") == {"n": 2}


def test_all_is_ordered_by_key(store):
    """STO-2: all returns every row ordered by key."""
    for k in ["c", "a", "b"]:
        store.put("t", k, {"k": k})
    assert [r["k"] for r in store.all("t")] == ["a", "b", "c"]
    assert store.all("empty") == []


def test_rows_are_copies(store):
    """STO-3: a returned row is a copy."""
    store.put("t", "a", {"n": 1, "tags": ["x"]})
    row = store.get("t", "a")
    row["n"] = 99
    row["tags"].append("y")
    assert store.get("t", "a") == {"n": 1, "tags": ["x"]}


def test_delete_reports_existence(store):
    """STO-4: delete removes the row and says whether it existed."""
    store.put("t", "a", {"n": 1})
    assert store.delete("t", "a") is True
    assert store.delete("t", "a") is False
    assert store.get("t", "a") is None


def test_tables_are_separate(store):
    """STO-5: the same key in two tables holds two rows."""
    store.put("t1", "a", {"n": 1})
    store.put("t2", "a", {"n": 2})
    assert store.get("t1", "a") == {"n": 1}
    assert store.get("t2", "a") == {"n": 2}
