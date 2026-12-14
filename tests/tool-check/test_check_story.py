# covers: tool-check, cli
"""Story of the check's arrows: an import is judged by the file it names, wherever the import root sits."""
import json, os

from story_kit import p8, project, schematic


def nested(a: str) -> None:
    """A project whose own code imports itself by a name that is not the package: demo/lib/a and demo/lib/b, as
    the tool's own tools/p8lib does, with each folder a module of its own."""
    for part in ("a", "b"):
        os.makedirs(os.path.join(a, "demo", "lib", part))
        with open(os.path.join(a, "demo", "lib", part, "__init__.py"), "w") as f:
            f.write("VALUE = 1\n" if part == "b" else "from lib.b import VALUE\n")
    schematic(a, lambda s: s["modules"].extend(
        [{"id": "lib-a", "name": "A", "layer": "domain", "tier": None, "prefix": "LA", "homes": ["demo/lib/a"], "files": []},
         {"id": "lib-b", "name": "B", "layer": "utility", "tier": None, "prefix": "LB", "homes": ["demo/lib/b"], "files": []}]))


def test_an_import_is_judged_by_the_file_it_names(tmp_path):
    """P8-21: p8 check judges an import by the file it names, wherever the project's import root sits, so a module
    that imports its own project by a name that is not the package is held to the arrows like any other."""
    a = project(tmp_path)
    nested(a)
    assert "demo/lib/a/__init__.py: imports lib.b but the schematic has no arrow lib-a -> lib-b" in p8(a, "check", ok=False)
    schematic(a, lambda s: s["arrows"].append(["lib-a", "lib-b"]))
    p8(a, "check")  # the crossing is drawn, so the same import passes


def test_a_module_publishes_an_interface_by_declaring_an_implementation(tmp_path):
    """P8-22: a module publishes an interface where it declares an implementation home, and then an import that
    does not go through that interface is named. A module that declares none publishes its whole home."""
    a = project(tmp_path)
    nested(a)
    schematic(a, lambda s: s["arrows"].append(["lib-a", "lib-b"]))
    p8(a, "check")  # lib-b has partitioned itself into nothing, so there is nothing behind it to reach past
    schematic(a, lambda s: s["modules"][-1].update(files=["demo/lib/b/_impl/__init__.py"]))
    assert "demo/lib/a/__init__.py: reaches behind the interface of lib-b (lib.b)" in p8(a, "check", ok=False)


PLANTED = {  # each file that breaks a rule, and what the check must say of it
    "demo/orders/_impl/__init__.py": ("import demo.store.interface\nimport fakes\nimport demo.nowhere\nLOG = 'refs/heads/shop-log'\n",
                                      ["imports demo.store.interface but the schematic has no arrow orders -> store", "imports a fake (fakes)",
                                       "import demo.nowhere has no declared runtime module", "ref shop-log is touched by the modules orders, store and is not drawn"]),
    "demo/store/_impl/__init__.py": ("import os\n\n\ndef bare(a, b):\n    return a\n\n\ndef long() -> None:\n" + "    print()\n" * 40 + "\n\ndef wide(n: int) -> None:\n"
                                     + "    if n:\n        pass\n" * 11 + "\n\nLOG = 'shop-log'\nMODE = os.environ['SHOP_MODE']\n",
                                     [":4 bare: no type on a, b", ":4 bare: no return type", ":8 long: 41 lines, the limit is 40", ":51 wide: 11 branches, the limit is 10"]),
    "demo/store/_impl/mode.ml": ("let mode = Sys.getenv_opt \"SHOP_MODE\"\n\nlet pick = function\n" + "  | _ -> 1\n" * 11, [":3 pick: 11 branches, the limit is 10"]),
    "demo/orders/_impl/mode.py": ("import os\nMODE = os.getenv('SHOP_MODE')\n", ["env SHOP_MODE is touched by the modules orders, store and is not drawn"]),
    "demo/orders/_impl/broken.py": ("def broken(:\n", [": does not parse ("]),
    "demo/store/_impl/rows.txt": ("row\n" * 301, [": 301 lines, the cap is 300. Split it."]),
    "tests/store/test_more.py": ("def test_a() -> None: pass\n" * 7, [": 8 gating tests on module store, the cap is 6."]),
    "café.txt": ("a name that Git quotes\n", [": in no module"]),
    ".github/workflows/w.yml": ("jobs: 1\n", [": the host refuses it"])}


def test_each_rule_names_what_breaks_it(tmp_path, monkeypatch):
    """CHK-32: p8 check names each fault planted in a project, one for each rule, and no other file.
    With CHK-28: a setting with a value it may not take is one of them."""
    a = project(tmp_path)
    p8(a, "check")
    (tmp_path / "bin").mkdir()
    (tmp_path / "bin" / "actionlint").write_text('#!/bin/sh\nfor f; do echo "$f: the host refuses it"; done; exit 1\n')
    os.chmod(tmp_path / "bin" / "actionlint", 0o755)
    monkeypatch.setenv("PATH", str(tmp_path / "bin") + os.pathsep + os.environ["PATH"])
    for path, (text, _) in PLANTED.items():
        os.makedirs(os.path.dirname(os.path.join(a, path)), exist_ok=True)
        with open(os.path.join(a, path), "w") as f:
            f.write(text)
    config = os.path.join(a, ".p8", "config.json")
    with open(config) as f:
        settings = json.load(f)
    with open(config, "w") as f:
        json.dump({**settings, "testing": {**settings["testing"], "cap_per_surface": 0}}, f)
    schematic(a, lambda s: s.update(things=[{"id": "odd", "owner": "store"}]))
    said = p8(a, "check", ok=False).splitlines()
    for path, (_, faults) in PLANTED.items():
        for fault in faults:
            assert any(path in l.split(": ")[0] and fault in l for l in said), "%s%s\n%s" % (path, fault, "\n".join(said))
    assert ".p8/config.json: setting testing.cap_per_surface is 0. It must be a whole number above zero." in said
    assert any(l.startswith(".p8/schematic.json: thing odd needs an id") for l in said)
    strange = [l for l in said if not l.startswith((".p8/", "check-workflows: ", "tests/store/test_contract.py, ", *PLANTED))]
    assert strange == []
