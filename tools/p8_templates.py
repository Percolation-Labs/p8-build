"""What p8 init writes into a new project: the text of each file it starts with."""

INTERFACE = '''"""Contract for {name}. The design stage writes this file. Agents read it and never change it.

Build signature: {pkg}.{mod}._impl.build() -> {name}
"""
from typing import Protocol


class {name}(Protocol):
    """Replace this with the operations {name} offers. Each one needs a clause in the commit that adds it."""
'''

UTIL = '''import importlib
import os

import pytest

# Gating runs test the real parts only. Set P8_FAKES=1 to check the fakes against the contracts as well.
KINDS = ["fake", "real"] if os.environ.get("P8_FAKES") else ["real"]


def real(module: str):
    """The real build function of a module, or skip the test if that module is not built yet."""
    try:
        impl = importlib.import_module("{pkg}.%s._impl" % module)
    except ModuleNotFoundError as e:
        if e.name and e.name.startswith("{pkg}.%s" % module):
            pytest.skip("%s is not built yet" % module)
        raise
    if not hasattr(impl, "build"):
        pytest.skip("%s has no build() yet" % module)
    return impl.build
'''

CONTRACT_TEST = '''"""Contract tests for {name}. Each docstring starts with the clause it tests."""
from tests.util import real


def test_{mod}_is_built():
    """{prefix}-0: {mod} exposes build()."""
    assert callable(real("{mod}"))
'''

README = '''# {project}

A P8 Build project.

- `p8 board` lists the cards. `p8 claim <card> --agent <you>` takes one and prints what it says: what to do, its rule and what closes it.
- A file is never edited where it lies. `p8 open <card> <path> --agent <you>` says where its copy is, and `p8 put <card> --agent <you>` puts the finished copies in. A commit takes nothing else.
- `.p8/schematic.json` is the source: modules, arrows and the cards on the board.
- `.p8/skills/` holds the rules agents follow.
- `{pkg}/<module>/interface.py` is a contract. `{pkg}/<module>/_impl/` is what one agent builds.
- A built module owns `{pkg}/<module>/_impl/` and `tests/<module>/`, and nothing else. A card names the modules it works on.
- Every `interface.py` and every `test_contract.py` belongs to the module `contracts`, so a builder cannot change its own contract.

Order of work: fill in the contracts and the arrows, write the fakes, then let agents claim cards.
'''


IGNORED = "__pycache__/\n.pytest_cache/\n*.pyc\n.p8/book/\n.p8/site/\n"  # what a run and a build leave behind
NO_PHILOSOPHY = ("# Philosophy\n\nNot signed off. This copy of p8 did not carry the philosophy of P8 Build, so it is not here. "
                 "Copy .p8/contracts/philosophy.md from the P8 Build repository before any agent starts.\n")
PROJECT_TEST = '''"""The test of the project module: the schematic is there and names its package."""
import json
import os


def test_schematic_names_the_package() -> None:
    """PRJ-0: .p8/schematic.json is readable and names the package {pkg}."""
    with open(os.path.join(os.path.dirname(__file__), "..", "..", ".p8", "schematic.json")) as f:
        assert json.load(f)["package"] == "{pkg}"
'''

OURS = "\n## This project\n\nNot signed off. What this project believes and what it refuses, beyond the above, as short statements an agent can decide from.\n"
