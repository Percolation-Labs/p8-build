import importlib

import pytest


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
