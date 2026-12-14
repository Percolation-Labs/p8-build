"""The check: jurisdiction, arrows, the crossings the topology must draw, the cap on tests of every module, the cap on lines of every text file, code
quality, whether the host will load the workflows and whether the stories declare what they call, judged with no model."""
from __future__ import annotations

import ast, json, os, subprocess, sys

from p8lib.gitio import Args, ENTRY, Json, P8DIR, ROOT, schematic
from p8lib.record import event, held_now
from p8lib.settings import setting
from p8lib.jurisdiction import declares_jurisdiction, owners, tracked
from p8lib.check.arrows import arrow_problems, package_sources, parsed
from p8lib.check.crossings import crossing_problems
from p8lib.check.caps import file_problems, ocaml_problems, ocaml_sources, quality_problems
from p8lib.check.stories import story_problems

def own_files(found: list[str]) -> list[str]:
    """The files this project's check judges, from the files a commit holds or could take. A folder with a schematic
    of its own is another project, with its own modules and settings, and its files are judged by the check run there."""
    # own_files(tracked()) is the one list of files the check judges. cmd_check takes it once for every rule, and the
    # Python pack of the core calls this same expression, so p8 check and p8b check cannot disagree on what they saw.
    mark = "/.p8/schematic.json"
    inner = tuple(f[:-len(mark)] + "/" for f in found if f.endswith(mark))
    return [f for f in found if not f.startswith(inner) and os.path.isfile(os.path.join(ROOT, f))]

def judged_nothing(files: list[str]) -> list[str]:
    """One line when the files Git listed are not this project's: none at all, or none that is its schematic. Git
    answers for whatever repository its environment names, and a check over another repository's files, or over no
    file, judged nothing here. It fails and says so, and never reports that schematic and code agree."""
    if ".p8/schematic.json" in files:
        return []
    ambient = os.environ.get("GIT_DIR")
    why = " GIT_DIR is set to %s, so Git answered for that repository. Judge the project's own: p8 check -C %s" % (ambient, ROOT) if ambient else ""
    return ["p8 check judged no file of the project in %s: Git listed %d files there, and not its .p8/schematic.json.%s" % (ROOT, len(files), why)]

def is_test_file(rel: str) -> bool:
    """Whether the test runner of this language collects a file by its name. Scratch tests gate nothing."""
    name = os.path.basename(rel)
    return name.endswith(".py") and (name.startswith("test_") or name.endswith("_test.py"))

def gated_module(rel: str, mods: list[Json]) -> str | None:
    """The module a test file gates: the one whose home folder it sits in, or else the one that lists it. A design
    module may list a contract test by its path to keep it from the builder, and the test still gates the builder."""
    by_home = owners(rel, [{"id": m["id"], "homes": m.get("homes", [])} for m in mods])
    found = by_home or owners(rel, mods)
    return found[0] if found else None

def tests_in(rel: str) -> int:
    """How many tests one file holds: its top-level test functions and the test methods of its test classes."""
    try:
        body = parsed(rel).body
    except SyntaxError:
        return 0
    funcs = [x for x in body if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))]
    for c in body:
        if isinstance(c, ast.ClassDef) and c.name.startswith("Test"):
            funcs += [x for x in c.body if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))]
    return sum(f.name.startswith("test_") for f in funcs)

def cap_problems(s: Json, files: list[str]) -> list[str]:
    """Modules gated by more tests than testing.cap_per_surface allows, counted over every tracked test file."""
    cap = setting("testing.cap_per_surface")
    held: dict[str, dict[str, int]] = {}
    for rel in files:
        mod = gated_module(rel, s["modules"]) if is_test_file(rel) else None
        if mod is not None:
            held.setdefault(mod, {})[rel] = tests_in(rel)
    return ["%s: %d gating tests on module %s, the cap is %d. Remove or merge one." % (", ".join(sorted(by)), sum(by.values()), mod, cap)
            for mod, by in sorted(held.items()) if sum(by.values()) > cap]

def written_by_hand(s: Json) -> list[str]:
    """Every pattern or hand-written box in the schematic. Jurisdiction is full paths, folders and module ids only."""
    bad = [".p8/schematic.json: module %s owns by a pattern (%s)" % (m["id"], w)
           for m in s["modules"] for w in m.get("files", []) + m.get("homes", []) if any(ch in w for ch in "*?[")]
    return bad + [".p8/schematic.json: card %s has a box written by hand" % c["id"] for c in s["cards"] if "box" in c]

def jurisdiction_problems(s: Json, files: list[str]) -> list[str]:
    """Files that belong to no module or to more than one, and anything in the schematic written as a pattern. A new
    file no commit holds yet is judged like a tracked one: a stray file is a hole, since no card can commit it."""
    if not declares_jurisdiction(s):
        print("finding: this schematic still uses pattern boxes, so no file is checked against a module")
        return []
    bad = []
    for f in files:
        found = owners(f, s["modules"])
        if not found:
            bad.append("%s: in no module" % f)
        elif len(found) > 1:
            bad.append("%s: in more than one module (%s)" % (f, " and ".join(found)))
    return bad + written_by_hand(s)

WORKFLOWS = ".github/workflows/"   # the one folder a host loads a workflow from, and it loads each file whole or not at all

CHECKER = os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(ENTRY))), "core", "ci", "check-workflows.sh")

def workflow_problems(files: list[str]) -> list[str]:
    """What the host will refuse to load, judged by the script that ships beside the tool. A host refuses a whole
    workflow file for one expression that reads a context it may not read there, and answers with a run that has no
    jobs, so nothing on the host says what was wrong: the cheapest place to learn of it is here, before the commit
    rather than after the merge. [PHIL-22] Every line the script prints is a problem, and a copy of the tool that
    does not carry the script judges no workflow and says so."""
    flows = [f for f in files if f.startswith(WORKFLOWS) and f.endswith((".yml", ".yaml"))]
    if not flows:
        return []
    if not os.path.isfile(CHECKER):
        print("finding: this copy of p8 does not carry %s, so none of the %d workflows was judged" % (CHECKER, len(flows)))
        return []
    r = subprocess.run(["sh", CHECKER, *flows], cwd=ROOT, capture_output=True, text=True)
    return [l for l in (r.stdout + r.stderr).splitlines() if l.strip()] if r.returncode else []

HOLE = ("p8: a file in no module is a hole in the schematic, whether a commit holds it or it is new in the folder, because no "
        "card can commit it. Move it into a module's folder, or ask for a module to own it: p8 need .p8/schematic.json "
        '--agent <you> --why "...". ' "If it is not the project's, delete it or name it in .gitignore.")

def unread() -> list[str]:
    """One line for each card with files open, since this check reads the shared folder and not a copy in somebody's
    scratch space. In the view p8 try makes nothing is open, so there it says nothing."""
    where = os.path.join(P8DIR, "scratch")
    out: list[str] = []
    for name in sorted(os.listdir(where)) if os.path.isdir(where) else []:
        if name.endswith(".json"):
            with open(os.path.join(where, name)) as f:
                held = len(json.load(f))
            if held:
                out.append("not read: %d files the card %s has open. Judge them with: p8 try %s --agent <you> -- p8 check" % (held, name[:-5], name[:-5]))
    return out

def cmd_check(a: Args) -> None:
    """Judge the project against its schematic and settings: jurisdiction, arrows, every crossing the code shows
    against the topology, the cap on gating tests, code quality, whether the host will load the project's
    workflows, and whether each story declares every module its last traced run called into. A check that judged no
    file of the project fails. It only reads: the run goes on the record when --agent names an agent with a card in
    hand, and a look at somebody's clone writes nothing to the team's board. Given -C DIR, as p8 check -C DIR, it judges the project at DIR, whatever GIT_DIR says."""
    files = own_files(tracked())
    s = schematic()
    bad = judged_nothing(files) or (jurisdiction_problems(s, files) + arrow_problems(s) + crossing_problems(ROOT, files, s) + cap_problems(s, files) + file_problems(files)
           + quality_problems(package_sources()) + ocaml_problems(ocaml_sources(files)) + workflow_problems(files) + story_problems(ROOT, files, s))
    agent = getattr(a, "agent", None)
    if agent and held_now(agent) and not os.environ.get("P8_NO_RECORD"):  # a build or a bisect step checks many times and must not fill the board
        event("check", violations=len(bad))
    print("\n".join(bad) if bad else "schematic and imports agree")
    for line in unread():
        print(line, file=sys.stderr)
    if any(b.endswith(": in no module") for b in bad):
        print(HOLE, file=sys.stderr)
    sys.exit(1 if bad else 0)
