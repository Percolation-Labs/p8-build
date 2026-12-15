"""Which module a file belongs to and which card may touch it, read from the schematic and never from a pattern."""
from __future__ import annotations

import fnmatch, json
from dataclasses import dataclass
from functools import lru_cache

from p8lib.gitio import Json, PREFIX, git, local, schematic
from p8lib.record import Card

MARK = "/.p8/schematic.json"    # a folder that holds this is a project of its own

@lru_cache(maxsize=1)
def nested() -> tuple[str, ...]:
    """The folders of the projects nested in this one, tracked or not. Each has its own schematic, modules and cards."""
    out = git("ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", ":(glob)**" + MARK).stdout
    return tuple(sorted({f[:-len(MARK)] for f in out.split("\0") if f.endswith(MARK)}))

def nested_in(path: str, among: tuple[str, ...] | None = None) -> str | None:
    """The nested project a file lies in, among the folders given or, when none are given, those in the folder now.
    None when the file is this project's own. A nested project's folder is not this project's: no module here owns a
    file in it, so no card here can hold it or commit it."""
    return next((n for n in (nested() if among is None else among) if path.startswith(n + "/")), None)

def owners(path: str, mods: list[Json]) -> list[str]:
    """Every module that claims a file. A module lists the file by its full path, or the file sits under one of the
    module's home folders and the deepest home wins. One owner is right, none is a hole, two is a mistake."""
    listed = [m["id"] for m in mods if path in m.get("files", [])]
    if listed:
        return listed
    under = [(len(h), m["id"]) for m in mods for h in m.get("homes", []) if path.startswith(h + "/")]
    deepest = max((n for n, _ in under), default=0)
    return [i for n, i in under if n == deepest]

def module_of_path(path: str) -> str | None:
    """The one module a file belongs to. None means a hole in the schematic."""
    found = owners(path, schematic()["modules"])
    return found[0] if found and nested_in(path) is None else None

def derived_of(path: str) -> str | None:
    """The command that rebuilds a derived file, as its module's entry declares it under derived, run at the project's
    root. None for a file that is written by hand. A derived file is never leased: a landing rebuilds it."""
    found = [m.get("derived", {}).get(path) for m in schematic()["modules"] if isinstance(m.get("derived"), dict)]
    return next((str(c) for c in found if c), None)

def box_of(card: Card) -> list[str]:
    """What a card may touch, for showing to a person: the homes and files of the modules in its surface."""
    if "surface" not in card:
        by_hand: list[str] = card.get("box", [])
        return by_hand
    mods = {m["id"]: m for m in schematic()["modules"]}
    return [h + "/" for i in card["surface"] for h in mods.get(i, {}).get("homes", [])] + [f for i in card["surface"] for f in mods.get(i, {}).get("files", [])]

def matches(path: str, patterns: list[str]) -> bool:
    """The old rule, kept only for a schematic that still writes boxes as patterns."""
    return any(fnmatch.fnmatch(path, pat) for pat in patterns)

def in_box(path: str, card: Card) -> bool:
    """Whether a card may touch a file."""
    if "surface" in card:  # derived from the schematic, never written by hand
        return module_of_path(path) in card["surface"]
    return nested_in(path) is None and matches(path, card["box"])  # a project whose schematic has no homes yet

@dataclass(frozen=True)
class Hold:
    """One card in play that has a module in its surface, and when it took it: a lease as the tool measures it."""
    module: str
    card: str
    holder: str | None
    since: float

def leased(c: Card) -> list[str]:
    """The files a card holds a file lease on: in hand, the files it has open; handed back open, the files it kept,
    so what was put is never left with no owner. Any other card holds nothing, whatever it lists."""
    if c.get("status") == "doing" or (c.get("status") == "open" and c.get("handed_back")):
        return list(c.get("files") or [])
    return []

def owner_of(path: str, cards: dict[str, Card]) -> tuple[str | None, str | None]:
    """The card that holds a file, and who holds it: the card that leases it, or else the first card in someone's
    hands whose box takes it in, which is where a need on it is answered. A card that is open, waiting or done holds
    nothing by its box, whoever its last holder was."""
    for cid, c in sorted(cards.items()):
        if path in leased(c):
            return cid, c.get("owner") or (c.get("handed_back") or {}).get("held_by")
    for cid, c in sorted(cards.items()):
        if c.get("status") == "doing" and in_box(path, c):
            return cid, c.get("owner")
    return None, None

def changed() -> dict[str, bool]:
    """Every changed file of the project, with whether it is new: one that no commit holds yet."""
    out: dict[str, bool] = {}
    for l in git("status", "--porcelain", "-uall").stdout.splitlines():
        names = l[3:].split(" -> ")  # a move is two changes: the old path is gone and the new path is new
        for i, name in enumerate(names):
            path = local(name.strip('"'))
            if path is not None and nested_in(path) is None:
                out[path] = l[0] in "?A" or (len(names) == 2 and i == 1)
    return out

def changed_paths() -> list[str]:
    """Every changed file of the project."""
    return list(changed())

GROUPS: tuple[str, ...] = ("yours", "theirs", "free", "hole", "new")  # inside the agent's surface; inside another card's;
# inside a module nobody holds; in no module, a hole in the schematic; inside the agent's surface and new to the last commit

def tracked() -> list[str]:
    """Every file of the project a commit holds or could take, as a path from the project root: the ones Git tracks
    and the new ones it does not ignore. A file that no commit holds yet, a taken-back commit's among them, is
    judged like any other, so no cap is dodged by a file that was never staged."""
    found = [local(f) for f in git("ls-files", "--full-name", "--cached", "--others", "--exclude-standard").stdout.splitlines()]
    return [f for f in found if f is not None and nested_in(f) is None]

def schematic_at(commit: str) -> Json | None:
    """The schematic as it stood at a commit, or None if the project had none there."""
    r = git("show", "%s:%s.p8/schematic.json" % (commit, PREFIX), check=False)
    return json.loads(r.stdout) if r.returncode == 0 else None
