"""Where a module's tests are, and a run of them in the folder, for p8 test. p8b done finds them the same way."""
from __future__ import annotations

import subprocess, sys, time
from typing import Callable

from p8lib.gitio import ROOT, schematic

ALL = ["tests"]                  # what judges a module with no tests of its own

def tests_of(module: str, there: Callable[[str], bool]) -> list[str]:
    """The folders that hold a module's tests, for p8 test, as p8b done finds them: the homes the schematic gives it under
    tests/ that are there, or all the tests when it has none. A schematic with no homes has them in tests/<module>."""
    found = next((m for m in schematic()["modules"] if m["id"] == module), None)
    if found is None:
        sys.exit("p8: no module %s in the schematic, so it has no tests to run." % module)
    homes: list[str] = found.get("homes") or ["tests/" + module]
    return [h for h in homes if h.split("/")[0] == "tests" and there(h)] or ALL

def run_tests(targets: list[str], where: str = ROOT) -> tuple[int, float, str]:
    """Run pytest on targets in the project, or in a copy of it: its status, the seconds it took and what it printed."""
    t0 = time.time()
    r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "-x", "-p", "no:cacheprovider", *targets], cwd=where, capture_output=True, text=True)
    return r.returncode, round(time.time() - t0, 2), (r.stdout + r.stderr)
