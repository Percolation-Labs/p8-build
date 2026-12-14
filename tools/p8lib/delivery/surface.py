"""What a change can break: the tests a commit or a delivery owes, read from the schematic, and the results that
already stand on the same content, so nothing is run twice on what it already passed on.

A test sits in a module's home, and a story says on its first line the modules whose clauses it proves (# covers:
..., p8lib.delivery.stories), which the trace of its runs holds it to. A change owes the tests of the modules it
touches and the stories that declare them, and at a delivery those of the modules one arrow away that use the ones
whose face it moved (p8lib.delivery.interface); behind an unchanged face the trunk build is the net. Under
verify.mode surface a commit owes the first, so it takes seconds, and a delivery owes both; lucky owes less and strict
owes every command of verify.commands. What a test ran on is itself, the files beside and above it that are not tests, and every file of the modules reachable by the arrows from its own module, from the modules it declares and from the module of the
tool's entry. Same content, same result: it is not run again. The trunk build runs everything and is the net.
"""
from __future__ import annotations

import hashlib, json, os
from dataclasses import dataclass

from p8lib.gitio import Json, OBJECTS, P8DIR, SEAT, TOP, git, local, tip
from p8lib.jurisdiction import owners, schematic_at
from p8lib.delivery.core import CORE
from p8lib.delivery.interface import faces
from p8lib.delivery.stories import covers, programs

PASSED = os.path.join(P8DIR, "verify-passed.json")  # the content each test passed on here. This machine's own

@dataclass(frozen=True)
class Plan:
    """What one verification owes. tests are run. known passed already on the content they would run on now.
    keys name that content for each test of either. reach is the modules whose tests the change owes."""
    tests: list[str]
    known: list[str]
    keys: dict[str, str]
    reach: list[str]

def is_test(path: str) -> bool:
    """Whether a file is a test that pytest collects by its name."""
    name = path.rsplit("/", 1)[-1]
    return name.startswith("test_") and name.endswith(".py")

def folder_of(path: str) -> str:
    """The folder a file sits in, from the project root. Empty at the root."""
    return path.rsplit("/", 1)[0] if "/" in path else ""

def users_of(arrows: list[list[str]], modules: set[str]) -> set[str]:
    """The modules with an arrow into any of these: the ones that use them."""
    return {a for a, b in arrows if b in modules}

def reach_of(arrows: list[list[str]], start: set[str]) -> set[str]:
    """Every module these reach by the arrows, themselves included."""
    seen, todo = set(start), list(start)
    while todo:
        here = todo.pop()
        for a, b in arrows:
            if a == here and b not in seen:
                seen.add(b)
                todo.append(b)
    return seen

def owed(mode: str, tier: str, touched: set[str], arrows: list[list[str]], faced: set[str] | None = None) -> set[str]:
    """The modules whose tests a change owes. surface: a commit owes its own modules' tests, a delivery those and the
    tests of every module one arrow away that uses one whose face moved (faced, or every module touched when None).
    lucky: a commit owes none, a delivery its own modules'. A test whose own file or support the change touched is
    owed whatever its module, except at a lucky commit."""
    if mode == "lucky":
        return set() if tier == "commit" else set(touched)
    return set(touched) if tier == "commit" else touched | users_of(arrows, touched if faced is None else faced)

def support_of(test: str, files: dict[str, str]) -> list[str]:
    """The files beside and above a test, below the project root, that are not tests: what pytest loads with it."""
    folder = folder_of(test)
    above = {folder[:i] for i in range(1, len(folder) + 1) if i == len(folder) or folder[i] == "/"}
    return [p for p in files if folder_of(p) in above and not is_test(p)]

def key_of(test: str, files: dict[str, str], module_of: dict[str, str], reach: set[str]) -> str:
    """The name of one test on what it runs on: the test, then itself, what is beside and above it, every file of
    the modules it reaches and the core its clean copy builds p8b from. The test is named apart from the content, because two tests can run on the same files and
    a pass of one says nothing of the other."""
    core = {p for p in files if p.startswith(CORE + "/")}  # the p8b a clean copy builds runs under every story
    mine = sorted({test, *support_of(test, files)} | {p for p, m in module_of.items() if m in reach} | core)
    return hashlib.sha1(("%s\0" % test + "".join("%s %s\n" % (p, files[p]) for p in mine)).encode()).hexdigest()

def owner_of(paths: list[str], mods: list[Json]) -> dict[str, str]:
    """Each path that belongs to a module, with that module."""
    return {p: found[0] for p in paths for found in [owners(p, mods)] if found}

def home_of(path: str, mods: list[Json]) -> str | None:
    """The module whose home folder holds a file, the deepest home winning. A test is that module's test even where
    another module lists the file itself, as the contracts module lists the contract tests it guards."""
    under = [(len(h), m["id"]) for m in mods for h in m.get("homes", []) if path.startswith(h + "/")]
    return max(under)[1] if under else None

def entry_module(module_of: dict[str, str]) -> str | None:
    """The module that holds the tool's entry, which every story runs through. None when the tool is not here."""
    return module_of.get(local(os.path.relpath(os.path.realpath(SEAT), TOP).replace(os.sep, "/")) or "")

def owes(test: str, module: str, reach: set[str], moved: set[str], files: dict[str, str], declared: set[str]) -> bool:
    """Whether a test is owed: its module or one it declares is reached, or the change touched the test or what it
    loads with it."""
    return module in reach or bool(declared & reach) or bool(moved & {test, *support_of(test, files)})

def driven(declared: set[str], s: Json) -> set[str]:
    """What a story declares, with every module a program it runs whole is built from. A story that declares the
    owner of a command started that program, which the trace sees only from outside, so a change to any module the
    owner reaches by the arrows can break the story and owes it: a core commit owes the stories that run p8b."""
    whole = declared & set(programs(s).values())
    return declared | reach_of(s.get("arrows", []), whole)

def plan_for(reach: set[str], moved: set[str], files: dict[str, str], s: Json, known: dict[str, str], declared: dict[str, set[str]]) -> Plan:
    """Pure: the tests of the modules reached, the stories that declare them and the tests of the files moved, split
    into those to run and those that passed already on the content they would run on now. declared is what each
    story's first line names."""
    mods, arrows = s.get("modules", []), s.get("arrows", [])
    module_of = owner_of(list(files), mods)
    homes = {p: m for p in files if is_test(p) for m in [home_of(p, mods)] if m}
    tests = sorted(p for p, m in homes.items() if owes(p, m, reach, moved, files, driven(declared.get(p, set()), s)))
    entry = {e for e in [entry_module(module_of)] if e}
    keys = {t: key_of(t, files, module_of, reach_of(arrows, {homes[t], module_of.get(t, homes[t])} | entry | declared.get(t, set()))) for t in tests}
    return Plan([t for t in tests if keys[t] not in known], [t for t in tests if keys[t] in known], keys, sorted(reach))

def decide(mode: str, tier: str, changed: list[str], files: dict[str, str], s: Json, known: dict[str, str], declared: dict[str, set[str]],
           faced: set[str] | None = None) -> Plan:
    """Pure: the plan for a change, given the files of the commit with their content names, the paths the change
    touched, the schematic it was made under, the keys tests already passed on and what each story declares."""
    reach = owed(mode, tier, set(owner_of(changed, s.get("modules", [])).values()), s.get("arrows", []), faced)
    return plan_for(reach, set() if (mode, tier) == ("lucky", "commit") else set(changed), files, s, known, declared)

def declared_in(files: dict[str, str]) -> dict[str, set[str]]:
    """What each test file of a commit declares on its first line, read from the objects by their content names."""
    out: dict[str, set[str]] = {}
    for test in (p for p in files if is_test(p)):
        found = OBJECTS.read(files[test])
        out[test] = covers(found[2].decode(errors="replace")) if found else set()
    return out

def files_at(commit: str) -> dict[str, str]:
    """Every file of the project a commit holds, as a path from the project root, with the name of its content."""
    out: dict[str, str] = {}
    for row in git("ls-tree", "-r", "--full-tree", commit).stdout.splitlines():
        meta, path = row.split("\t", 1)
        mine = local(path)
        if mine is not None:
            out[mine] = meta.split()[2]
    return out

def changed_between(base: str | None, head: str) -> list[str]:
    """The paths a change touched, from the project root: from base to head, or head alone without a base."""
    span = [base, head] if base else ["--root", head]
    out = git("diff-tree", "-r", "--no-commit-id", "--name-only", *span).stdout.splitlines()
    return [p for p in (local(f) for f in out) if p]

def passed_here() -> dict[str, str]:
    """The content keys tests have passed on, on this machine, each with what the run said."""
    try:
        with open(PASSED) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}

def remember(plan: Plan, summary: str) -> None:
    """Keep the keys of the tests a run passed, so the same content is not tested again here."""
    known = passed_here()
    known.update({plan.keys[t]: summary for t in plan.tests})
    with open(PASSED + ".new", "w") as f:
        json.dump(known, f)
    os.replace(PASSED + ".new", PASSED)

MAIN = "refs/remotes/origin/main"  # what a delivery is measured from: the trunk as origin last showed it

def base_of(tier: str, head: str) -> str | None:
    """Where the change starts: a commit's parent, or for a delivery the point where it leaves origin's main. None
    when there is nothing before it, and then every file counts as touched."""
    if tier == "delivery" and not tip(MAIN):
        return None
    if tier == "delivery":
        return git("merge-base", MAIN, head, check=False).stdout.strip() or None
    return git("rev-parse", "-q", "--verify", head + "^", check=False).stdout.strip() or None

def planned(mode: str, tier: str, head: str, since: str | None = None) -> Plan:
    """The plan for one commit at one tier, read from Git: what it touched, under the schematic it was made with.
    since overrides where the change starts: a replay's is the old merge-base, so both sides of the merge count, and
    no earlier pass stands for one of its tests, because a test's content key reaches only the modules the schematic
    draws, and a merge meets what one side's test imports without an arrow (S14)."""
    files, base = files_at(head), since or base_of(tier, head)
    changed, s = changed_between(base, head), schematic_at(head) or {}
    faced = moved_faces(changed, files, files_at(base) if base else {}, s) if tier == "delivery" else None
    return decide(mode, tier, changed, files, s, {} if since else passed_here(), declared_in(files), faced)

def moved_faces(changed: list[str], head: dict[str, str], base: dict[str, str], s: Json) -> set[str]:
    """The modules a delivery gave a new face to, read from the objects on either side of it."""
    def read(path: str, side: str) -> str | None:
        blob = (base if side == "base" else head).get(path)
        found = OBJECTS.read(blob) if blob else None
        return found[2].decode(errors="replace") if found else None
    return faces(changed, owner_of(changed, s.get("modules", [])), read, set(head))

def told(plan: Plan, summary: str) -> str:
    """What a run says once it is planned: how many tests ran and what they said, how many stood already, and for
    which modules."""
    ran = "%d test files run%s" % (len(plan.tests), ": " + summary if summary else "")
    return "%s, %d passed before on the same content, owed by %s" % (ran, len(plan.known), ", ".join(plan.reach) or "no module")

def standing(module: str, head: str) -> str | None:
    """What the tests of one module said when they last passed here, on exactly the content they would run on at
    this commit. None when one of them would run again, or the module has no tests of its own. A story elsewhere
    that declares the module is not one of its tests."""
    known, files, s = passed_here(), files_at(head), schematic_at(head) or {}
    plan = plan_for({module}, set(), files, s, known, declared_in(files))
    own = [t for t in plan.known + plan.tests if home_of(t, s.get("modules", [])) == module]
    kept = [t for t in own if t in plan.known]
    return known[plan.keys[kept[0]]] if kept and kept == own else None
