# covers: tool-check, tool-jurisdiction
"""Story of the check's arrows: an import is judged by the file it names, wherever the import root sits."""
import os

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
