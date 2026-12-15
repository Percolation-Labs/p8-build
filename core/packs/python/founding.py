"""What a new Python project starts with, as p8b init asks the pack: the package, the fakes and the tests, one
contract stub and one contract test for each module, its README and what Git ignores. The core writes each file that
is not there yet."""
import os, re, shutil, subprocess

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

- `p8 status --cards` lists the cards. `p8 claim <card> --agent <you>` takes one and prints what it says: what to do, its rule and what closes it.
- A file is never edited where it lies. `p8 open <card> <path> --agent <you>` says where its copy is, and `p8 put <card> --agent <you>` puts the finished copies in. A commit takes nothing else.
- `.p8/schematic.json` is the source: modules, arrows and the cards on the board.
- `.p8/skills/` holds the rules agents follow.
- `{pkg}/<module>/interface.py` is a contract. `{pkg}/<module>/_impl/` is what one agent builds.
- A built module owns `{pkg}/<module>/_impl/` and `tests/<module>/`, and nothing else. A card names the modules it works on.
- Every `interface.py` and every `test_contract.py` belongs to the module `contracts`, so a builder cannot change its own contract.

Order of work: fill in the contracts and the arrows, write the fakes, then let agents claim cards.
'''


IGNORED = "__pycache__/\n.pytest_cache/\n*.pyc\n.p8/site/\n"  # what a run and a build leave behind
PROJECT_TEST = '''"""The test of the project module: the schematic is there and names its package."""
import json
import os


def test_schematic_names_the_package() -> None:
    """PRJ-0: .p8/schematic.json is readable and names the package {pkg}."""
    with open(os.path.join(os.path.dirname(__file__), "..", "..", ".p8", "schematic.json")) as f:
        assert json.load(f)["package"] == "{pkg}"
'''

def files(package: str, project: str, modules: list[list[str]]) -> dict[str, str]:
    """The files of a project, by their path in it: with no modules the whole start, with modules only what each adds."""
    out: dict[str, str] = {}
    if project:
        out.update({package + "/__init__.py": "", package + "/app.py": '"""The composition root. The join stage builds the parts here and passes each one what it depends on."""\n',
                    "fakes/__init__.py": '"""In-memory fakes, written from the contracts. Built code never imports this."""\n',
                    "tests/__init__.py": "", "tests/util.py": UTIL.replace("{pkg}", package), "tests/project/__init__.py": "",
                    "tests/project/test_schematic.py": PROJECT_TEST.replace("{pkg}", package)})
    for m, prefix in modules:
        out.update({"%s/%s/__init__.py" % (package, m): "", "%s/%s/interface.py" % (package, m): INTERFACE.format(name=m.capitalize(), pkg=package, mod=m),
                    "tests/%s/__init__.py" % m: "", "tests/%s/test_contract.py" % m: CONTRACT_TEST.format(name=m.capitalize(), mod=m, prefix=prefix)})
    if project:
        out.update({".gitignore": IGNORED, "README.md": README.format(project=project, pkg=package)})
    return out


# Whether pytest is installed for an interpreter, asked without importing it: finding it costs a tenth of loading it.
FINDS_PYTEST = "import importlib.util, sys; sys.exit(importlib.util.find_spec('pytest') is None)"


def missing() -> list[str]:
    """What the first build would fail on, said now: pytest in the python3 that p8 commit and the build run tests with."""
    if not shutil.which("python3"):
        return ["p8 init: there is no python3 on your PATH. p8 commit and p8b build run this project's tests with it."]
    if subprocess.run(["python3", "-c", FINDS_PYTEST], capture_output=True).returncode:
        return ["p8 init: the python3 on your PATH (%s) has no pytest. p8 commit and p8b build run this project's tests with it "
                "and will fail until it is there. Install it: python3 -m pip install pytest" % shutil.which("python3")]
    return []


def faces(root: str, package: str, modules: list[str]) -> dict[str, list[str]]:
    """The operations each module's interface offers, as the acceptance screen shows them."""
    def read(*path: str) -> str:
        p = os.path.join(root, *path)
        return open(p).read() if os.path.exists(p) else ""
    return {m: [o.rstrip(":") for o in re.findall(r"^    def (\w+\(.*)$", read(package, m, "interface.py"), re.M)] for m in modules}
