"""Which module a file belongs to and which card may touch it, read from the schematic and never from a pattern."""
from __future__ import annotations

import fnmatch, json
from dataclasses import dataclass
from functools import lru_cache

from p8lib.gitio import Json, PREFIX, git, local, schematic
from p8lib.record import Card, all_cards, events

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
    return nested_in(path) is None and matches(path, card["box"])  # a project whose schematic has no homes yet

@dataclass(frozen=True)
class Hold:
    """One card in play that has a module in its surface, and when it took it: a lease as the tool measures it."""
    module: str
    card: str
    holder: str | None
    since: float

@dataclass(frozen=True)
class FileHold:
    """One card that holds a file on a lease, and when it leased it. module is the file's module, for the words."""
    path: str
    module: str | None
    card: str
    holder: str | None
    since: float

def leased(c: Card) -> list[str]:
    """The files a card holds a file lease on: in hand, the files it has open; handed back open, the files it kept,
    so what was put is never left with no owner. Any other card holds nothing, whatever it lists."""
    if c.get("status") == "doing" or (c.get("status") == "open" and c.get("handed_back")):
        return list(c.get("files") or [])
    return []

@lru_cache(maxsize=1)
def taken_at() -> dict[tuple[str, str], float]:
    """When each card was claimed by the agent who has it, under (card, ""), and when it leased each file."""
    out: dict[tuple[str, str], float] = {}
    by: dict[str, str | None] = {}
    for e in events():
        if e["kind"] == "claim" and by.get(e["card"]) != e.get("agent"):
            by[e["card"]], out[(e["card"], "")] = e.get("agent"), e["t"]
        elif e["kind"] == "lease":
            out.update({(e["card"], p): e["t"] for p in e.get("files") or []})
    return out

def overlaps(cards: dict[str, Card]) -> dict[str, list[FileHold]]:
    """Every file that more than one card leases, a fault, with its holds in the order they were taken. The lease
    decides once, so only a board written apart on two devices, or by hand, can hold one. Two cards in one module on
    files apart are no fault: a module is where a card may work, and only its files and its contract are held."""
    by: dict[str, list[tuple[str, Card]]] = {}
    for cid, c in sorted(cards.items()):
        for p in dict.fromkeys(leased(c)):
            by.setdefault(p, []).append((cid, c))
    shared = {p: cs for p, cs in by.items() if len(cs) > 1}
    took = taken_at() if shared else {}
    return {p: sorted((FileHold(p, module_of_path(p), cid, c.get("owner") or (c.get("handed_back") or {}).get("held_by"),
                            took.get((cid, p), took.get((cid, ""), 0.0))) for cid, c in cs), key=lambda h: (h.since, h.card))
            for p, cs in shared.items()}

def lost_to(cid: str, cards: dict[str, Card]) -> dict[str, FileHold]:
    """The files a card leases that another card leased first, each with the hold that has it."""
    return {p: hs[0] for p, hs in overlaps(cards).items() if hs[0].card != cid and any(h.card == cid for h in hs)}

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
    """Every file of the project a commit holds or could take, as a path from the project root: the ones Git tracks
    and the new ones it does not ignore. A file that no commit holds yet, a taken-back commit's among them, is
    judged like any other, so no cap is dodged by a file that was never staged."""
    found = [local(f) for f in git("ls-files", "--full-name", "--cached", "--others", "--exclude-standard").stdout.splitlines()]
    return [f for f in found if f is not None and nested_in(f) is None]

def schematic_at(commit: str) -> Json | None:
    """The schematic as it stood at a commit, or None if the project had none there."""
    r = git("show", "%s:%s.p8/schematic.json" % (commit, PREFIX), check=False)
    return json.loads(r.stdout) if r.returncode == 0 else None

def in_box_at(path: str, card: Card, then: Json | None) -> bool:
    """Whether a card's box took in a file when a commit was made. A file may have moved to another module since,
    so the commit is judged by the schematic it was made under, with the modules the card was extended into. A card
    that schematic does not draw, because it was done and out of the drawing before its work landed or was opened on
    the board alone, is judged by the surface the board gives it."""
    drawn = next((c for c in (then or {}).get("cards", []) if c["id"] == card["id"]), None)
    if then is None or (drawn is None and not ("surface" in card and declares_jurisdiction(then))):
        return in_box(path, card)
    if drawn is not None and "surface" not in drawn:
        return matches(path, drawn.get("box", []))
    found = owners(path, then["modules"])
    return bool(found) and found[0] in (drawn or card)["surface"] + card.get("extended", [])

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
