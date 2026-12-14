"""Python dependencies use the schematic's file ownership, as claims do.

An import names a file, and the module of an import is the module that owns
that file. The dotted name is read from the project root when it begins with
the package, and from the package folder when it begins with something the
package holds, so a tool whose own code sits under the package folder and
imports it by its own name is judged like any other code.

The design stage may hold interface.py while its implementation home names the
runtime module. A composition module wires implementations; other modules see
only interfaces. Every dependency still needs an arrow or an aspect.
"""
from __future__ import annotations

import ast, os
from p8lib.gitio import Json, PKG, ROOT
from p8lib.jurisdiction import declares_jurisdiction, owners


def owned(path: str, mods: list[Json]) -> str | None:
    """The unambiguous declared holder of a file, whether or not it exists yet."""
    found = owners(path, mods)
    return found[0] if len(found) == 1 else None


def implementation(path: str, mods: list[Json]) -> str | None:
    """The runtime module behind a package's design-owned interface or marker."""
    return owned(path + "/_impl/__init__.py", mods)


def below_package(path: str) -> str | None:
    """The folder under the package a path lies in, which is the module of a schematic that owns no file yet."""
    parts = path.split("/")
    return parts[1] if len(parts) > 2 and parts[0] == PKG else None


def import_base(name: str) -> str | None:
    """Where a dotted import is read from, as a path prefix: nothing when the name begins with the package itself,
    and the package folder when the name begins with something the package holds, as the tool's own p8lib does.
    None when the import lands outside the project's code. The second case is read off the folder, because what is
    on the import path is a fact about the project's layout and the schematic says nothing about it."""
    head = name.split(".")[0]
    if head == PKG:
        return ""
    inside = os.path.join(ROOT, PKG, head)
    return PKG + "/" if os.path.isdir(inside) or os.path.isfile(inside + ".py") else None


def import_path(name: str) -> str | None:
    """The project path a dotted import names, without an extension, or None for an import outside the project."""
    base = import_base(name)
    return None if base is None else base + "/".join(name.split("."))


def module_of(path: str, s: Json) -> str | None:
    """Declared ownership, except that a design-held interface describes its runtime module."""
    mods = s["modules"]
    if not declares_jurisdiction(s):
        return below_package(path)
    holder = owned(path, mods)
    if path.endswith("/interface.py") and any(m["id"] == holder and m["layer"] == "group" for m in mods):
        return implementation(path.rsplit("/", 1)[0], mods) or holder
    return holder


def package_sources() -> list[str]:
    """Every Python source file in the configured package."""
    return [os.path.relpath(os.path.join(folder, name), ROOT)
            for folder, _, files in os.walk(os.path.join(ROOT, PKG)) for name in sorted(files) if name.endswith(".py")]


def parsed(rel: str, root: str = ROOT) -> ast.Module:
    """The syntax tree of a source file."""
    with open(os.path.join(root, rel)) as source:
        return ast.parse(source.read())


def imported_names(tree: ast.Module) -> list[str]:
    """Absolute imports. Relative import analysis is unchanged by ownership resolution."""
    names: list[str] = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            names += [item.name for item in node.names]
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            names.append(node.module)
    return names


def imported_module(path: str, s: Json) -> str | None:
    """Resolve a public interface through its implementation, other imports through their file."""
    mods = s["modules"]
    if not declares_jurisdiction(s):
        return below_package(path)
    if path.endswith("/interface"):
        return module_of(path + ".py", s)
    if os.path.isfile(os.path.join(ROOT, path + ".py")):
        return owned(path + ".py", mods)
    return implementation(path, mods) or owned(path + "/__init__.py", mods)


def interfaces_of(module: Json) -> set[str]:
    """The files a module publishes as its interface: the one beside each implementation home it declares, and any
    it lists by path. A module that declares no implementation home has partitioned itself into none, so it
    publishes its whole home and there is nothing behind it to reach past."""
    roots = [home[:-len("/_impl")] for home in module.get("homes", []) if home.endswith("/_impl")]
    roots += [path[:-len("/_impl/__init__.py")] for path in module.get("files", []) if path.endswith("/_impl/__init__.py")]
    public = {root + "/interface.py" for root in roots}
    public.update(path for path in module.get("files", []) if path.endswith("/interface.py"))
    return public


def through_interface(path: str, target: str, s: Json) -> bool:
    """An interface is beside a declared implementation home, never inside an implementation."""
    if "_impl" in path.split("/"):
        return False
    if not declares_jurisdiction(s):
        return path == "%s/%s/interface" % (PKG, target)
    public = interfaces_of(next((m for m in s["modules"] if m["id"] == target), {}))
    return not public or path + ".py" in public


def import_fact(name: str, s: Json) -> dict[str, object]:
    """What one import is, with no judgement: the module of this project it lands in, whether it goes through that
    module's interface, and whether it brings in a fake. The language pack of the core reports its facts with this,
    so p8 check and p8b check cannot resolve one import two ways."""
    path = import_path(name)
    target = imported_module(path, s) if path is not None else None
    return {"name": name, "target": target, "fake": name.split(".")[0] == "fakes",
            "interface": bool(path and target and through_interface(path, target, s))}


def import_problems(rel: str, me: str, name: str, s: Json) -> list[str]:
    """Arrows are declared between runtime modules; only composition may wire implementations."""
    bad = ["%s: imports a fake (%s)" % (rel, name)] if name.split(".")[0] == "fakes" else []
    path = import_path(name)
    if path is None:
        return bad
    target = imported_module(path, s)
    if target is None:
        return bad + ["%s: import %s has no declared runtime module" % (rel, name)]
    if target == me:
        return bad
    aspects = {m["id"] for m in s["modules"] if m["layer"] == "aspect"}
    composition = {m["id"] for m in s["modules"] if m["layer"] == "composition"}
    if target not in aspects and [me, target] not in s["arrows"]:
        bad.append("%s: imports %s but the schematic has no arrow %s -> %s" % (rel, name, me, target))
    elif me not in composition and not through_interface(path, target, s):
        bad.append("%s: reaches behind the interface of %s (%s)" % (rel, target, name))
    return bad


def arrow_problems(s: Json) -> list[str]:
    """Invalid endpoints and imports that the declared runtime module may not make."""
    ids = {m["id"] for m in s["modules"]}
    bad = [".p8/schematic.json: arrow %s -> %s names undeclared module %s" % (a, b, node)
           for a, b in s["arrows"] for node in dict.fromkeys((a, b)) if node not in ids]
    for rel in package_sources():
        me = module_of(rel, s)
        if me is None:
            continue
        try:
            tree = parsed(rel)
        except SyntaxError as error:
            bad.append("%s: does not parse (%s)" % (rel, error.msg))
            continue
        for name in imported_names(tree):
            bad += import_problems(rel, me, name, s)
    return bad
