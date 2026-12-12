"""Which module a file belongs to and which card may touch it, read from the schematic and never from a pattern.

Uses: gitio, record.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    owners(path: str, mods: list[Json]) -> list[str]
        Every module that claims a file.
    module_of_path(path: str) -> str | None
        The one module a file belongs to.
    declares_jurisdiction(s: Json) -> bool
        Whether the schematic says which module owns which file.
    box_of(card: Card) -> list[str]
        What a card may touch, for showing to a person: the homes and files of the modules in its surface.
    matches(path: str, patterns: list[str]) -> bool
        The old rule, kept only for a schematic that still writes boxes as patterns.
    in_box(path: str, card: Card) -> bool
        Whether a card may touch a file.
    owner_of(path: str, cards: dict[str, Card]) -> tuple[str | None, str | None]
        The card whose box takes in a file, and who holds it.
    changed() -> dict[str, bool]
        Every changed file of the project, with whether it is new: one that no commit holds yet.
    changed_paths() -> list[str]
        Every changed file of the project.
    changes(cards: dict[str, Card]) -> list[Change]
        Every changed file with its module and the card in someone's hands that takes it in.
    group_of(c: Change, agent: str | None, declared: bool) -> str
        The group a changed file falls in for this agent.
    delta(agent: str | None) -> dict[str, list[Change]]
        Every changed file, under the group it falls in for this agent.
    tracked() -> list[str]
        Every file of the project that Git tracks, as a path from the project root.
    schematic_at(commit: str) -> Json | None
        The schematic as it stood at a commit, or None if the project had none there.
    in_box_at(path: str, card: Card, then: Json | None) -> bool
        Whether a card's box took in a file when a commit was made.
    box_leaks() -> tuple[int, list[tuple[str, str, str]]]
        Files committed outside the box of the card the commit names, as that box stood at the commit.
"""
from p8 import (  # noqa: F401
    owners,
    module_of_path,
    declares_jurisdiction,
    box_of,
    matches,
    in_box,
    owner_of,
    changed,
    changed_paths,
    Change,
    GROUPS,
    changes,
    group_of,
    delta,
    tracked,
    schematic_at,
    in_box_at,
    box_leaks)
