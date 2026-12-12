"""Contract tests for Store. Each docstring starts with the clause it tests."""
import pytest

from fakes import FakeStore
from tests.util import KINDS, real


@pytest.fixture(params=KINDS)
def store(request):
    return FakeStore() if request.param == "fake" else real("store")()


def test_all_is_ordered_by_key(store):
    """STO-2: all returns every row ordered by key."""
    for k in ["c", "a", "b"]:
        store.put("t", k, {"k": k})
    assert [r["k"] for r in store.all("t")] == ["a", "b", "c"]
    assert store.all("empty") == []


def test_delete_reports_existence(store):
    """STO-4: delete removes the row and says whether it existed."""
    store.put("t", "a", {"n": 1})
    assert store.delete("t", "a") is True
    assert store.delete("t", "a") is False
    assert store.get("t", "a") is None
