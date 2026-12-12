"""The check: jurisdiction, arrows, the cap on gating tests and code quality, judged with no model.

Uses: gitio, record, settings, jurisdiction.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    module_of(path: str) -> str | None
        The module of the package a source file belongs to by its folder, for the arrow rule.
    package_sources() -> list[str]
        Every Python file of the package, as a path from the project root.
    parsed(rel: str) -> ast.Module
        The syntax tree of one source file of the project.
    imported_names(tree: ast.Module) -> list[str]
        Every module name a file imports.
    import_problems(rel: str, me: str, name: str, arrows: set[tuple[str, str]], aspects: set[str]) -> list[str]
        What is wrong with one import in one file of module me: a fake, a missing arrow or a reach behind an interface.
    arrow_problems(s: Json) -> list[str]
        Imports that the schematic does not allow, in every file that belongs to a module.
    cap_problems(s: Json) -> list[str]
        Surfaces with more gating tests than testing.cap_per_surface allows.
    written_by_hand(s: Json) -> list[str]
        Every pattern or hand-written box in the schematic.
    jurisdiction_problems(s: Json) -> list[str]
        Tracked files that belong to no module or to more than one, and anything in the schematic written as a pattern.
    cmd_check(a: Args) -> None
        Judge the project against its schematic and settings: jurisdiction, arrows, the cap on gating tests and code quality.
    untyped(where: str, f: FunctionNode) -> list[str]
        The parameters and the return of one function that have no type.
    function_problems(where: str, f: FunctionNode, q: dict[str, Json]) -> list[str]
        What one function breaks of the quality settings: its types, its length and its branches.
    quality_problems() -> list[str]
        Typing and size rules from the quality settings, checked on every function in the package.
"""
from p8 import (  # noqa: F401
    FunctionNode,
    module_of,
    package_sources,
    parsed,
    imported_names,
    import_problems,
    arrow_problems,
    cap_problems,
    written_by_hand,
    jurisdiction_problems,
    cmd_check,
    BRANCHES,
    untyped,
    function_problems,
    quality_problems)
