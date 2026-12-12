"""p8 init: set up a new project that follows the P8 Build process.

    p8 init DIR --package NAME --modules a,b,c

Works in any folder, inside a Git repository or not. Writes the schematic, every setting at its default, the rules,
the skills, the philosophy of P8 Build, one contract stub and one box for each module, and the board.
The contracts are stubs. The design stage fills them in before any agent claims a card.
"""
import argparse, json, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.dirname(HERE)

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

- `.p8/schematic.json` is the source: modules, arrows and the cards on the board.
- `.p8/skills/` holds the rules agents follow.
- `{pkg}/<module>/interface.py` is a contract. `{pkg}/<module>/_impl/` is what one agent builds.
- A built module owns `{pkg}/<module>/_impl/` and `tests/<module>/`, and nothing else. A card names the modules it works on.
- Every `interface.py` and every `test_contract.py` belongs to the module `contracts`, so a builder cannot change its own contract.

Order of work: fill in the contracts and the arrows, write the fakes, then let agents claim cards.
'''


RESERVED: dict[str, str] = {"contracts": "CON", "app": "ACC", "project": "PRJ"}  # the modules no builder holds
TAKEN: dict[str, str] = {"util": "tests/util.py, the helper every contract test imports",
                         "acceptance": "tests/acceptance, the acceptance tests of the join"}  # a test folder of that name would hide it
IGNORED = "__pycache__/\n.pytest_cache/\n*.pyc\n.p8/book/\n.p8/site/\n"  # what a run and a build leave behind
NO_PHILOSOPHY = ("# Philosophy\n\nNot signed off. This copy of p8 did not carry the philosophy of P8 Build, so it is not here. "
                 "Copy .p8/contracts/philosophy.md from the P8 Build repository before any agent starts.\n")


def write(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def prefixes(mods: list[str]) -> dict[str, str]:
    out: dict[str, str] = {}
    seen: set[str] = set(RESERVED.values())  # the design modules keep their prefixes
    for m in mods:
        p = re.sub(r"[^A-Z]", "", m.upper())[:3] or "MOD"
        base, n = p, 2
        while p in seen:
            p, n = "%s%d" % (base, n), n + 1
        seen.add(p)
        out[m] = p
    return out


def arguments(argv: list[str]) -> tuple[str, str, list[str]]:
    """The folder, the package and the modules asked for. Stops on a name that cannot be used."""
    ap = argparse.ArgumentParser(prog="p8 init")
    ap.add_argument("dir")
    ap.add_argument("--package", required=True)
    ap.add_argument("--modules", required=True, help="comma separated, for example store,orders,api")
    a = ap.parse_args(argv)
    mods = [m.strip() for m in a.modules.split(",") if m.strip()]
    ident = re.compile(r"^[a-z][a-z0-9_]*$")
    for word in [a.package] + mods:
        if not ident.match(word):
            sys.exit("p8 init: %r is not a usable name. Use lower case letters, digits and underscores." % word)
    for m in mods:
        if m in RESERVED:
            sys.exit("p8 init: %r is the name of a design module. Choose another name for the module you build." % m)
        if m in TAKEN:
            sys.exit("p8 init: a module named %r would hide %s. Choose another name." % (m, TAKEN[m]))
    if len(set(mods)) != len(mods):
        sys.exit("p8 init: a module is listed twice")
    root = os.path.abspath(a.dir)
    if os.path.exists(os.path.join(root, ".p8")):
        sys.exit("p8 init: %s is already a project" % root)
    return root, a.package, mods


ABOUT = ("This file is the source. Boxes are modules, arrows are allowed dependencies. Nothing may import across a missing arrow. "
         "NO PATTERNS. Every tracked file belongs to exactly one module: the module lists the file by its full path in files, or the "
         "file sits under one of the module's homes, and a listed file wins over a home. A built module owns its implementation folder "
         "{pkg}/<module>/_impl and its test folder tests/<module>, and nothing else. The module contracts belongs to the design stage: "
         "it lists every interface.py, every test_contract.py and every package marker by full path, and its home is fakes. So an "
         "interface and its implementation are never in the same module, and the agent that builds a module cannot commit a change to "
         "its contract, its fake or its gating tests. The module app belongs to the join stage: the composition root and the acceptance "
         "tests. The module project holds this folder and the README. A card names modules in surface and its box is exactly those "
         "modules. No box is written by hand.")


def design_modules(package: str, mods: list[str]) -> list[dict[str, object]]:
    """The three modules no builder holds. contracts lists every interface, contract test and package marker by its
    full path, app is the composition root and the acceptance tests, project is the settings and the README."""
    markers = [f for m in mods for f in ("%s/%s/__init__.py" % (package, m), "%s/%s/interface.py" % (package, m))]
    gates = ["tests/%s/test_contract.py" % m for m in mods]
    return [
        {"id": "contracts", "name": "Contracts", "layer": "group", "tier": None, "prefix": RESERVED["contracts"], "table": None,
         "homes": ["fakes"], "files": markers + gates + ["tests/__init__.py", "tests/util.py"]},
        {"id": "app", "name": "Composition root", "layer": "composition", "tier": None, "prefix": RESERVED["app"], "table": None,
         "homes": ["tests/acceptance"], "files": ["%s/__init__.py" % package, "%s/app.py" % package]},
        {"id": "project", "name": "Project", "layer": "group", "tier": None, "prefix": RESERVED["project"], "table": None,
         "homes": [".p8"], "files": [".gitignore", "README.md"]}]


def draft_schematic(project: str, package: str, pre: dict[str, str]) -> dict[str, object]:
    """A built module owns its implementation folder and its test folder and nothing else. Its interface and its
    gating contract test belong to the design module contracts, so every file has exactly one module and the agent
    that builds a module cannot commit a change to its own contract. No pattern is written anywhere."""
    built: list[dict[str, object]] = [
        {"id": m, "name": m.capitalize(), "layer": "domain", "tier": None, "prefix": pre[m], "table": None,
         "homes": ["%s/%s/_impl" % (package, m), "tests/%s" % m], "files": []} for m in pre]
    return {
        "name": project, "package": package, "about": ABOUT.replace("{pkg}", package),
        "status": "draft, not signed off",
        "modules": built + design_modules(package, list(pre)),
        "arrows": [],
        "cards": [{"id": m, "module": m, "title": "Build %s" % m, "surface": [m]} for m in pre],
    }


def write_settings(root: str, schematic: dict[str, object]) -> None:
    """The schematic, the skills and the rules that hold for any project. The settings come after, in settings_file."""
    write(os.path.join(root, ".p8", "schematic.json"), json.dumps(schematic, indent=2) + "\n")
    shutil.copytree(os.path.join(HOME, "skills"), os.path.join(root, ".p8", "skills"))
    shutil.copyfile(os.path.join(HERE, "p8_rules.json"), os.path.join(root, ".p8", "rules.json"))


def settings_file(root: str) -> None:
    """Every setting at its default, as the settings module declares them, so the file and p8 settings never differ.
    The settings module finds its project from the current folder, so it is asked once the schematic is there."""
    os.chdir(root)
    sys.path.insert(0, HERE)
    from p8lib.settings import defaults
    write(os.path.join(root, ".p8", "config.json"), json.dumps(defaults(), indent=2) + "\n")


def write_soft_contracts(root: str) -> bool:
    """The philosophy of P8 Build as it is signed off, taken from the copy of p8 that runs, and stubs for the
    language and the design. Says whether this copy carried the philosophy."""
    soft = os.path.join(root, ".p8", "contracts")
    ours = os.path.join(HOME, ".p8", "contracts", "philosophy.md")
    carried = os.path.exists(ours)
    write(os.path.join(soft, "philosophy.md"), open(ours).read() if carried else NO_PHILOSOPHY)
    write(os.path.join(soft, "language.md"), "# Language\n\nNot signed off. One word for one thing. List the words the product uses and the words it never uses.\n")
    write(os.path.join(soft, "design", "README.md"), "# Design language\n\nNot signed off. Put the HTML mockups here. A mockup is the contract.\n")
    return carried


def write_code(root: str, package: str, pre: dict[str, str]) -> None:
    """The package, the fakes and the tests, with one contract stub and one contract test for each module."""
    write(os.path.join(root, package, "__init__.py"), "")
    write(os.path.join(root, package, "app.py"), '"""The composition root. The join stage builds the parts here and passes each one what it depends on."""\n')
    write(os.path.join(root, "fakes", "__init__.py"), '"""In-memory fakes, written from the contracts. Built code never imports this."""\n')
    write(os.path.join(root, "tests", "__init__.py"), "")
    write(os.path.join(root, "tests", "util.py"), UTIL.replace("{pkg}", package))
    for m in pre:
        write(os.path.join(root, package, m, "__init__.py"), "")
        write(os.path.join(root, package, m, "interface.py"), INTERFACE.format(name=m.capitalize(), pkg=package, mod=m))
        write(os.path.join(root, "tests", m, "__init__.py"), "")
        write(os.path.join(root, "tests", m, "test_contract.py"), CONTRACT_TEST.format(name=m.capitalize(), mod=m, prefix=pre[m]))


def start_board(root: str) -> None:
    """Make the folder a Git repository if it is not inside one, then open the board and install the push guard."""
    inside = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=root, capture_output=True, text=True)
    if inside.returncode:
        subprocess.run(["git", "init", "-q", "-b", "main"], cwd=root, check=True)
    settings_file(root)
    subprocess.run([sys.executable, os.path.join(HERE, "p8.py"), "init-board"], cwd=root, check=True)
    subprocess.run([sys.executable, os.path.join(HERE, "p8.py"), "guard"], cwd=root, check=True)


def missing_on_this_machine(carried: bool) -> list[str]:
    """What the first build would fail on, said now: the philosophy the package should carry, and pytest in the
    python3 that verify.commands and the build run the project's tests with."""
    out: list[str] = []
    if not carried:
        out.append("p8 init: this copy of p8 does not carry the philosophy of P8 Build. .p8/contracts/philosophy.md says so and is not signed off.")
    if not shutil.which("python3"):
        out.append("p8 init: there is no python3 on your PATH. p8 commit and p8b build run this project's tests with it.")
    elif subprocess.run(["python3", "-c", "import pytest"], capture_output=True).returncode:
        out.append("p8 init: the python3 on your PATH (%s) has no pytest. p8 commit and p8b build run this project's tests with it "
                   "and will fail until it is there. Install it: python3 -m pip install pytest" % shutil.which("python3"))
    return out


def main(argv: list[str]) -> None:
    root, package, mods = arguments(argv)
    os.makedirs(root, exist_ok=True)
    project = os.path.basename(root)
    pre = prefixes(mods)
    write_settings(root, draft_schematic(project, package, pre))
    carried = write_soft_contracts(root)
    write_code(root, package, pre)
    write(os.path.join(root, ".gitignore"), IGNORED)
    if not os.path.exists(os.path.join(root, "README.md")):
        write(os.path.join(root, "README.md"), README.format(project=project, pkg=package))
    start_board(root)
    print("project %s is ready in %s" % (project, root))
    print("next: fill in the contracts under %s/, add the arrows to .p8/schematic.json, then commit the design." % package)
    for line in missing_on_this_machine(carried):
        print(line)


if __name__ == "__main__":
    main(sys.argv[1:])
