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

A P8 Build project. Replace this paragraph with what you are building and who it is for.

## Start here

Run these commands from this folder, with the installed `p8` and `p8b` on PATH:

```sh
p8 --version
p8b --version
p8 status --cards
p8 settings
p8 check
```

The Python entry layer needs Python 3.10+. Tests need pytest in the `python3` on PATH. Use a virtual environment outside this repository and install pytest there with `python3 -m pip install pytest`.

For local experiments without origin, set `export P8_OFFLINE=1`. Unset it when deliberately connecting to a remote. A local experiment needs no hosting account.

## Finish the founding

If you started with `p8 init DIR` and no modules, the board lists the founding cards. Start with `p8 claim 1-brief --agent Ada`; each claim prints what to do and what closes the card. Work through brief, settings, soft contracts, schematic, interfaces, acceptance and first building cards.

While holding `4-schematic`, add your chosen modules with `p8 init . --modules store,orders`. Add the arrows, check the schematic and follow the card's commit instructions. At `6-acceptance`, `p8 init . --accept` shows the design; `p8 init . --accept "Your name"` records acceptance when the person agrees.

If you supplied `--modules` at creation, the board starts with module cards instead. Complete the design and make its initial commit before sharing the workspace. This shortcut does not create the first code commit. The generated interfaces and tests are stubs, not a working application.

## Read the map

- `.p8/schematic.json` names modules, ownership, dependencies and cards.
- `.p8/config.json` holds changed settings; use `p8 settings` to see effective values.
- `.p8/contracts/` holds project beliefs, vocabulary and design contracts.
- `.p8/skills/` holds the operating rules for agents.
- `{pkg}/<module>/interface.py` declares a contract; `{pkg}/<module>/_impl/` holds its implementation.
- `fakes/` holds contract-based substitutes; `tests/` holds the tests.
- Every `interface.py` and `test_contract.py` belongs to `contracts`. Implementation cards cannot change their own contracts unless their surface includes that module.

## Work on a card

Replace `CARD`, `MODULE` and `PATH` with names from your project. Use your own agent name consistently.

```sh
p8 roster --agent Ada --role builder --at local
p8 claim CARD --agent Ada
p8 who PATH
p8 open CARD PATH --agent Ada
```

Edit the scratch copy whose path `open` prints, never the shared file. Then:

```sh
p8 try CARD --agent Ada -- python3 -m pytest tests/MODULE -q
p8 try CARD --agent Ada -- p8 check
p8 progress CARD --agent Ada --step 1 --of 1 --note "Behavior demonstrated"
p8 put CARD --agent Ada
p8 commit CARD --agent Ada -m "module: what is now true"
p8 test MODULE --agent Ada
p8 done CARD --agent Ada
```

`try` overlays your copies on finished work; `put` publishes finished files together; `commit` verifies the committed work. `done` requires a card commit and passing evidence. Stub tests can skip unimplemented modules: inspect the counts, not just the exit code.

Need more scope? Use `p8 claim CARD --module MODULE --why "..." --agent Ada`. If another holder blocks it, record a need with `p8 need PATH --why "..." --agent Ada`. Read messages with `p8 hear --to Ada --last 5`. Hand work back with `p8 park CARD --open --why "..." --agent Ada`.

## Build and inspect

```sh
p8b build
p8b site
p8 status --cards --all
```

Open `.p8/site/index.html` in a browser. A full build runs checks, tests, scenarios when a catalogue exists, trunk reporting and site generation. A green scaffold with skipped tests does not prove the application is built.

## Deliver

When origin is configured, unset `P8_OFFLINE` and run `p8 sync`. `p8 verify --agent Ada` verifies work locally. `p8 pr NAME --title "ADR: the decision" --body FILE` pushes a decision-bearing branch; FILE is an ADR outside the repository with Context, Decision, Consequences and Alternatives rejected sections. Merge by rebase on your host, then run `p8 follow`.

The default guard refuses direct pushes to an existing main. No tests run on hosted pull requests under this process: local verification precedes delivery, and the central build tests the trunk. Hosting workflows require separate setup; init does not install this repository's GitHub automation.

Use `p8 <command> --help` for arguments and `p8b --help` for build stages. The extended walkthrough is at https://github.com/Percolation-Labs/p8-build/blob/main/docs/cli.md.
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
