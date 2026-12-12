"""Which module a file belongs to and which card may touch it, read from the schematic and never from a pattern."""
from __future__ import annotations

import fnmatch, json
from dataclasses import dataclass

from p8lib.gitio import Json, PREFIX, git, local, schematic
from p8lib.record import Card, all_cards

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
    return found[0] if found else None

def declares_jurisdiction(s: Json) -> bool:
    """Whether the schematic says which module owns which file. One that does not still uses pattern boxes."""
    return any(m.get("files") or m.get("homes") for m in s["modules"])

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
    return matches(path, card["box"])  # a project whose schematic has no homes yet

def owner_of(path: str, cards: dict[str, Card]) -> tuple[str | None, str | None]:
    """The card whose box takes in a file, and who holds it. A card in someone's hands comes before one that is not."""
    for cid, c in sorted(cards.items(), key=lambda kc: kc[1]["status"] != "doing"):
        if in_box(path, c):
            return cid, c.get("owner")
    return None, None

def changed() -> dict[str, bool]:
    """Every changed file of the project, with whether it is new: one that no commit holds yet."""
    out: dict[str, bool] = {}
    for l in git("status", "--porcelain", "-uall").stdout.splitlines():
        names = l[3:].split(" -> ")  # a move is two changes: the old path is gone and the new path is new
        for i, name in enumerate(names):
            path = local(name.strip('"'))
            if path is not None:
                out[path] = l[0] in "?A" or (len(names) == 2 and i == 1)
    return out

def changed_paths() -> list[str]:
    """Every changed file of the project."""
    return list(changed())

@dataclass(frozen=True)
class Change:
    """One changed file and where it falls: its module, and the card in someone's hands that has that module."""
    path: str
    new: bool
    module: str | None
    card: str | None
    holder: str | None

GROUPS: dict[str, str] = {
    "yours": "inside your surface, will be committed",
    "theirs": "inside another card's surface",
    "free": "inside a module nobody holds, extend to take it",
    "hole": "in no module, a hole in the schematic",
    "new": "inside your surface and new, so the last commit does not have them"}

def changes(cards: dict[str, Card]) -> list[Change]:
    """Every changed file with its module and the card in someone's hands that takes it in."""
    doing = {k: c for k, c in cards.items() if c["status"] == "doing"}
    return [Change(path, new, module_of_path(path), *owner_of(path, doing)) for path, new in sorted(changed().items())]

def group_of(c: Change, agent: str | None, declared: bool) -> str:
    """The group a changed file falls in for this agent. A schematic that declares no jurisdiction has only boxes,
    so a file in no box is its hole."""
    if declared and c.module is None:
        return "hole"
    if c.card and c.holder == agent:
        return "new" if c.new else "yours"
    if c.card:
        return "theirs"
    return "free" if declared else "hole"

def delta(agent: str | None) -> dict[str, list[Change]]:
    """Every changed file, under the group it falls in for this agent."""
    declared = declares_jurisdiction(schematic())
    out: dict[str, list[Change]] = {g: [] for g in GROUPS}
    for c in changes(all_cards()):
        out[group_of(c, agent, declared)].append(c)
    return out

def tracked() -> list[str]:
    """Every file of the project that Git tracks, as a path from the project root."""
    found = [local(f) for f in git("ls-files", "--full-name").stdout.splitlines()]
    return [f for f in found if f is not None]

def schematic_at(commit: str) -> Json | None:
    """The schematic as it stood at a commit, or None if the project had none there."""
    r = git("show", "%s:%s.p8/schematic.json" % (commit, PREFIX), check=False)
    return json.loads(r.stdout) if r.returncode == 0 else None

def in_box_at(path: str, card: Card, then: Json | None) -> bool:
    """Whether a card's box took in a file when a commit was made. A file may have moved to another module since,
    so the commit is judged by the schematic it was made under, with the modules the card was extended into."""
    drawn = next((c for c in (then or {}).get("cards", []) if c["id"] == card["id"]), None)
    if then is None or drawn is None:
        return in_box(path, card)
    if "surface" not in drawn:
        return matches(path, drawn.get("box", []))
    found = owners(path, then["modules"])
    return bool(found) and found[0] in drawn["surface"] + card.get("extended", [])

def box_leaks() -> tuple[int, list[tuple[str, str, str]]]:
    """Files committed outside the box of the card the commit names, as that box stood at the commit. Only commits
    made through p8 commit carry a Card line, so only those are judged. Returns (files judged, list of leaks)."""
    cards = all_cards()
    log = git("log", "--reverse", "--name-only", "--format=@@%h|%an|%(trailers:key=Card,valueonly,separator=%x2C)").stdout
    total = 0
    leaks: list[tuple[str, str, str]] = []
    card: Card | None = None
    then: Json | None = None
    sha = author = ""
    for line in log.splitlines():
        path = local(line)
        if line.startswith("@@"):
            sha, author, cid = line[2:].split("|", 2)
            card = cards.get(cid.strip())
            then = schematic_at(sha) if card else None
        elif line.strip() and card and path is not None:
            total += 1
            if not in_box_at(path, card, then):
                leaks.append((sha, author, line))
    return total, leaks
