import importlib
import os

import pytest

# Gating runs test the real parts only. The fakes are checked against the contracts on request:
#   P8_FAKES=1 python3 -m pytest tests
# That run is needed only when a contract or a fake changes.
KINDS = ["fake", "real"] if os.environ.get("P8_FAKES") else ["real"]


def real(module: str):
    """The real build function of a module, or skip the test if that module is not built yet."""
    try:
        impl = importlib.import_module("shop.%s._impl" % module)
    except ModuleNotFoundError as e:
        if e.name and e.name.startswith("shop.%s" % module):
            pytest.skip("%s is not built yet" % module)
        raise
    if not hasattr(impl, "build"):
        pytest.skip("%s has no build() yet" % module)
    return impl.build
