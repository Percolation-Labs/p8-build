"""The processor seconds each test file costs: a pytest plugin the tool loads in the clean copy it verifies.

The seconds of a test file are those of its tests, the programs they started included. It sits beside p8.py, outside
the package, so pytest can load it without running the tool's own imports, which look for a project as they load.
"""
from __future__ import annotations

import json, os
from typing import Any

import pytest

OUT = "P8_CALLS_OUT"  # where the seconds are written, named by the tool that runs the tests
SELF = "p8_calls"  # this plugin's name in PYTEST_PLUGINS


def processor() -> float:
    """The processor seconds this process and the programs it waited for have used so far."""
    t = os.times()
    return t.user + t.system + t.children_user + t.children_system


class Spent:
    """The processor seconds of each test file, in a project rooted at root."""

    def __init__(self, root: str, out: str) -> None:
        self.root, self.out, self.now, self.mark = root + os.sep, out, "", processor()
        self.spent: dict[str, float] = {}

    def charge(self) -> None:
        """Put the processor seconds since the last mark on the test file running."""
        here = processor()
        if self.now:
            self.spent[self.now] = self.spent.get(self.now, 0.0) + here - self.mark
        self.mark = here

    @pytest.hookimpl(tryfirst=True)
    def pytest_runtest_setup(self, item: Any) -> None:
        """The test file whose fixtures and test run next."""
        self.charge()
        self.now = os.path.relpath(os.path.realpath(str(item.path)), self.root).replace(os.sep, "/")

    def pytest_sessionfinish(self, session: Any) -> None:
        """Write what each test file cost, the last one's seconds charged first."""
        self.charge()
        self.now = ""
        with open(self.out, "w") as f:
            json.dump({t: {"secs": round(s, 2)} for t, s in self.spent.items()}, f)


def pytest_configure(config: Any) -> None:
    """Measure when the tool asked for it. The request is taken out of the environment, so a test that runs the tool,
    which may verify a project of its own, measures nothing of this one."""
    out = os.environ.pop(OUT, None)
    plugins = [p for p in os.environ.pop("PYTEST_PLUGINS", "").split(",") if p and p != SELF]
    if plugins:
        os.environ["PYTEST_PLUGINS"] = ",".join(plugins)
    if out:
        config.pluginmanager.register(Spent(os.path.realpath(os.getcwd()), out), "p8 calls")
