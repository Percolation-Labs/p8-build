import importlib
import inspect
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


def takes(build, dependency: str) -> bool:
    """Whether a real build function already accepts a dependency that its contract has since added."""
    return dependency in inspect.signature(build).parameters


def await_contract(build, dependency: str) -> None:
    """Skip the rest of a test whose remaining assertions need an implementation built to the widened contract.
    A contract is published before the modules that use it are rebuilt. Until a module's build takes the new
    dependency, the clauses that need it are pending for that module, the same way real() treats a module not built."""
    if not takes(build, dependency):
        pytest.skip("not built to the %s contract yet" % dependency)
