"""The trace of what each test file really calls: a pytest plugin the tool loads in the clean copy it verifies.

It records, for each test file, the processor seconds its tests cost, every source file under the project whose functions ran while that file's tests
ran, in the test's own process, and every program those tests started. Running a module's body on import is not a
call into it. sys.monitoring reports the first start of each code object once per test and is then told to stay
silent there, so the trace costs one callback per function a test reaches, not one per call. A Python without
sys.monitoring (before 3.12) takes no trace, and nothing is judged against one. It sits beside p8.py, outside the
package, so pytest can load it without running the tool's own imports, which look for a project as they load.
"""
from __future__ import annotations

import json, os, sys
from types import CodeType
from typing import Any

import pytest

OUT = "P8_CALLS_OUT"  # where the trace is written, named by the tool that runs the tests
SELF = "p8_calls"  # this plugin's name in PYTEST_PLUGINS


def processor() -> float:
    """The processor seconds this process and the programs it waited for have used so far."""
    t = os.times()
    return t.user + t.system + t.children_user + t.children_system


class Calls:
    """The files and programs each test file reached, in a project rooted at root."""

    def __init__(self, root: str, out: str) -> None:
        self.root, self.out, self.now, self.mark = root + os.sep, out, "", processor()
        self.seen: dict[str, dict[str, set[str]]] = {}
        self.spent: dict[str, float] = {}

    def charge(self) -> None:
        """Put the processor seconds since the last mark, the programs started included, on the test file running."""
        here = processor()
        if self.now:
            self.spent[self.now] = self.spent.get(self.now, 0.0) + here - self.mark
        self.mark = here

    def at(self, path: str) -> None:
        """The test file whose tests run from now on."""
        self.charge()
        self.now = os.path.relpath(os.path.realpath(path), self.root).replace(os.sep, "/")
        self.seen.setdefault(self.now, {"files": set(), "programs": set()})
        sys.monitoring.restart_events()  # every function is reported again, once, for this test

    def started(self, code: CodeType, offset: int) -> Any:
        """A function started: keep its file when it is under the project, then stay silent there for this test."""
        if self.now and code.co_name != "<module>" and code.co_filename.startswith(self.root) and code.co_filename != __file__:
            self.seen[self.now]["files"].add(code.co_filename[len(self.root):].replace(os.sep, "/"))
        return sys.monitoring.DISABLE

    def heard(self, event: str, args: tuple[Any, ...]) -> None:
        """A program started: keep its name, and every argument that is a file under the project as a file reached."""
        if self.now and event == "subprocess.Popen":
            argv = [str(x) for x in args[1]] if isinstance(args[1], (list, tuple)) else str(args[1] or args[0]).split()
            self.seen[self.now]["programs"].add(os.path.basename(argv[0]) if argv else "")
            self.seen[self.now]["files"].update(a[len(self.root):] for a in argv[1:] if a.startswith(self.root))

    def written(self) -> None:
        """Write the trace, each set as a sorted list, with the processor seconds each test file cost."""
        with open(self.out, "w") as f:
            json.dump({t: {**{k: sorted(v) for k, v in s.items()}, "secs": round(self.spent.get(t, 0.0), 2)} for t, s in self.seen.items()}, f)


def free_tool() -> int | None:
    """A sys.monitoring tool id nobody holds, or None when all are taken."""
    return next((i for i in range(6) if sys.monitoring.get_tool(i) is None), None)


class Plugin:
    """The hooks of one traced run."""

    def __init__(self, calls: Calls, tool: int) -> None:
        self.calls, self.tool = calls, tool

    @pytest.hookimpl(tryfirst=True)
    def pytest_runtest_setup(self, item: Any) -> None:
        """The test file whose fixtures and test run next."""
        self.calls.at(str(item.path))

    def pytest_sessionfinish(self, session: Any) -> None:
        """Stop tracing, so nothing is reported while the interpreter shuts down, and write what was traced."""
        sys.monitoring.set_events(self.tool, 0)
        sys.monitoring.free_tool_id(self.tool)
        self.calls.charge()  # the last test file's seconds, before no file is running
        self.calls.now = ""
        self.calls.written()


def pytest_configure(config: Any) -> None:
    """Start tracing when the tool asked for it. The request is taken out of the environment, so a test that runs
    the tool, which may verify a project of its own, starts no trace of this one."""
    out = os.environ.pop(OUT, None)
    plugins = [p for p in os.environ.pop("PYTEST_PLUGINS", "").split(",") if p and p != SELF]
    if plugins:
        os.environ["PYTEST_PLUGINS"] = ",".join(plugins)
    tool = free_tool() if out and hasattr(sys, "monitoring") else None
    if tool is None:
        return
    calls = Calls(os.path.realpath(os.getcwd()), out)
    sys.monitoring.use_tool_id(tool, "p8 calls")
    sys.monitoring.register_callback(tool, sys.monitoring.events.PY_START, calls.started)
    sys.monitoring.set_events(tool, sys.monitoring.events.PY_START)
    sys.addaudithook(calls.heard)
    config.pluginmanager.register(Plugin(calls, tool), "p8 calls")
