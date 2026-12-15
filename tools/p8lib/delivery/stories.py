"""Stories declare what they prove.

A test file says on its first line the modules whose clauses it asserts, as `# covers: tool-claim, tool-record`.
The agent who writes the story writes that line, as it would draw an arrow, and the surface owes the story to a
change of any module it names. Every story reaches the whole tool through its entry, so what it reaches says
nothing of what it proves, and reaching more than it declares is allowed: the trunk build catches what the surface
misses.
"""
from __future__ import annotations

from p8lib.gitio import Json

COVERS = "# covers:"

def covers(text: str) -> set[str]:
    """The modules a test file declares on its first line. None declared is an empty set."""
    first = text.split("\n", 1)[0]
    return {m.strip() for m in first[len(COVERS):].split(",") if m.strip()} if first.startswith(COVERS) else set()

def programs(s: Json) -> dict[str, str]:
    """Each program the schematic names as a command of one word, with the module that owns it."""
    return {t["id"].split()[1]: t["owner"] for t in s.get("things", []) if t["id"].startswith("command ") and len(t["id"].split()) == 2}
