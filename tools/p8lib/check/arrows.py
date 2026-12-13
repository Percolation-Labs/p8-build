"""Python dependencies use the schematic's file ownership, as claims do.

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


def module_of(path: str, s: Json) -> str | None:
    """Declared ownership, except that a design-held interface describes its runtime module."""
    mods = s["modules"]
    if not declares_jurisdiction(s):
        parts = path.split("/")
        return parts[1] if len(parts) > 2 and parts[0] == PKG else None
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


def imported_module(name: str, s: Json) -> str | None:
    """Resolve a public interface through its implementation, other imports through their file."""
    if not name.startswith(PKG + "."):
        return None
    parts, mods = name.split("."), s["modules"]
    path = "/".join(parts)
    if not declares_jurisdiction(s):
        return parts[1]
    if parts[-1] == "interface":
        return module_of(path + ".py", s)
    if os.path.isfile(os.path.join(ROOT, path + ".py")):
        return owned(path + ".py", mods)
    return implementation(path, mods) or owned(path + "/__init__.py", mods)


def through_interface(name: str, target: str, s: Json) -> bool:
    """An interface is beside a declared implementation home, never inside an implementation."""
    parts = name.split(".")
    if "_impl" in parts:
        return False
    if not declares_jurisdiction(s):
        return name == "%s.%s.interface" % (PKG, target)
    module = next((m for m in s["modules"] if m["id"] == target), {})
    homes = module.get("homes", [])
    roots = [home[:-6] if home.endswith("/_impl") else home for home in homes]
    roots += [path[:-len("/_impl/__init__.py")] for path in module.get("files", []) if path.endswith("/_impl/__init__.py")]
    public = {root + "/interface.py" for root in roots}
    public.update(path for path in module.get("files", []) if path.endswith("/interface.py"))
    return "/".join(parts) + ".py" in public


def import_problems(rel: str, me: str, name: str, s: Json) -> list[str]:
    """Arrows are declared between runtime modules; only composition may wire implementations."""
    bad = ["%s: imports a fake (%s)" % (rel, name)] if name.split(".")[0] == "fakes" else []
    target = imported_module(name, s)
    if target is None:
        if name.startswith(PKG + "."):
            bad.append("%s: import %s has no declared runtime module" % (rel, name))
        return bad
    if target == me:
        return bad
    aspects = {m["id"] for m in s["modules"] if m["layer"] == "aspect"}
    composition = {m["id"] for m in s["modules"] if m["layer"] == "composition"}
    if target not in aspects and [me, target] not in s["arrows"]:
        bad.append("%s: imports %s but the schematic has no arrow %s -> %s" % (rel, name, me, target))
    elif me not in composition and not through_interface(name, target, s):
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
