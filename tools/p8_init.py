"""p8 init: set up a new project that follows the P8 Build process.

    p8 init DIR                                  a project from a name alone: its board opens with the founding cards
    p8 init DIR --modules a,b,c                  in a project made that way, at the card 4-schematic: add its modules
    p8 init DIR --accept [NAME]                  at the card 6-acceptance: show the founding, and with a name accept it
    p8 init DIR --package NAME --modules a,b,c   a project whose modules are known, with one building card for each

Works in any folder, inside a Git repository or not. Writes the schematic, every setting at its default, the rules,
the skills, the philosophy of P8 Build, one contract stub and one box for each module, and the board.
The contracts are stubs. The design stage fills them in before any agent claims a card.
"""
import argparse, json, os, re, shlex, shutil, subprocess, sys

from p8_founding import accept, founding_cards, is_founding
from p8_templates import CONTRACT_TEST, IGNORED, INTERFACE, NO_PHILOSOPHY, OURS, PROJECT_TEST, README, UTIL

HERE = os.path.dirname(os.path.abspath(__file__))
HOME = os.path.dirname(HERE)

RESERVED: dict[str, str] = {"contracts": "CON", "app": "ACC", "project": "PRJ"}  # the modules no builder holds
TAKEN: dict[str, str] = {"util": "tests/util.py, the helper every contract test imports",
                         "acceptance": "tests/acceptance, the acceptance tests of the join"}  # a test folder of that name would hide it


def put(files: dict[str, str]) -> None:
    """Write files of a project that is in use the way every command of the tool does, so no commit calls them edited
    in place. The caller has gone to the project first, since the tool finds it from the current folder."""
    from p8lib.delivery.written import put_files
    put_files({path: text.encode() for path, text in files.items()})


def write(path: str, text: str) -> None:
    """Write a file that is not there yet. A file that exists is the project's own and is never written over."""
    if os.path.exists(path):
        return
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def prefixes(mods: list[str]) -> dict[str, str]:
    out: dict[str, str] = {}
    seen: set[str] = set(RESERVED.values())  # the design modules keep their prefixes
    for m in mods:
        p = re.sub(r"[^A-Z]", "", m.upper())[:3] or "MOD"
        base, n = p, 2
        while p in seen:
            p, n = "%s%d" % (base, n), n + 1
        seen.add(p)
        out[m] = p
    return out


def usable(package: str, mods: list[str]) -> None:
    """Stop on a name that cannot be a package or a module."""
    ident = re.compile(r"^[a-z][a-z0-9_]*$")
    for word in [package] + mods:
        if not ident.match(word):
            sys.exit("p8 init: %r is not a usable name. Use lower case letters, digits and underscores." % word)
    for m in mods:
        if m in RESERVED:
            sys.exit("p8 init: %r is the name of a design module. Choose another name for the module you build." % m)
        if m in TAKEN:
            sys.exit("p8 init: a module named %r would hide %s. Choose another name." % (m, TAKEN[m]))
    if len(set(mods)) != len(mods):
        sys.exit("p8 init: a module is listed twice")


def arguments(argv: list[str]) -> tuple[str, str, list[str], bool]:
    """The folder, the package, the modules asked for and whether they are added to a project started from a name
    alone. Stops on a name that cannot be used and on a project that already has its modules."""
    ap = argparse.ArgumentParser(prog="p8 init", description="Make a project. With DIR alone its board opens with the founding cards, "
                                 "and the modules are added at the card 4-schematic with: p8 init DIR --modules a,b,c")
    ap.add_argument("dir")
    ap.add_argument("--package", help="the name of the code package. Without it, the name of the folder")
    ap.add_argument("--modules", default="", help="comma separated, for example store,orders,api")
    ap.add_argument("--accept", nargs="?", const="", metavar="NAME", help="show what the founding holds, and with a name record that this person accepts it")
    a = ap.parse_args(argv)
    root = os.path.abspath(a.dir)
    if a.accept is not None:
        accept(root, a.accept, os.path.join(HERE, "p8.py"))
        sys.exit(0)
    mods = [m.strip() for m in a.modules.split(",") if m.strip()]
    adding = os.path.exists(os.path.join(root, ".p8"))
    if adding:
        with open(os.path.join(root, ".p8", "schematic.json")) as f:
            was = json.load(f)
        if not mods or not is_founding(was["cards"]) or len(was["modules"]) > len(RESERVED):
            sys.exit("p8 init: %s is already a project" % root)
    package: str = was["package"] if adding else a.package or re.sub(r"[^a-z0-9_]", "_", os.path.basename(root).lower())
    usable(package, mods)
    return root, package, mods, adding


ABOUT = ("This file is the source. Boxes are modules, arrows are allowed dependencies. Nothing may import across a missing arrow. "
         "NO PATTERNS. Every tracked file belongs to exactly one module: the module lists the file by its full path in files, or the "
         "file sits under one of the module's homes, and a listed file wins over a home. A built module owns its implementation folder "
         "{pkg}/<module>/_impl and its test folder tests/<module>, and nothing else. The module contracts belongs to the design stage: "
         "it lists every interface.py, every test_contract.py and every package marker by full path, and its home is fakes. So an "
         "interface and its implementation are never in the same module, and the agent that builds a module cannot commit a change to "
         "its contract, its fake or its gating tests. The module app belongs to the join stage: the composition root and the acceptance "
         "tests. The module project holds this folder and the README. A card names modules in surface and its box is exactly those "
         "modules. No box is written by hand.")


def design_modules(package: str, mods: list[str]) -> list[dict[str, object]]:
    """The three modules no builder holds. contracts lists every interface, contract test and package marker by its
    full path, app is the composition root and the acceptance tests, project is the settings and the README."""
    markers = [f for m in mods for f in ("%s/%s/__init__.py" % (package, m), "%s/%s/interface.py" % (package, m))]
    gates = ["tests/%s/test_contract.py" % m for m in mods]
    return [
        {"id": "contracts", "name": "Contracts", "layer": "group", "tier": None, "prefix": RESERVED["contracts"], "table": None,
         "homes": ["fakes"], "files": markers + gates + ["tests/__init__.py", "tests/util.py"]},
        {"id": "app", "name": "Composition root", "layer": "composition", "tier": None, "prefix": RESERVED["app"], "table": None,
         "homes": ["tests/acceptance"], "files": ["%s/__init__.py" % package, "%s/app.py" % package]},
        {"id": "project", "name": "Project", "layer": "group", "tier": None, "prefix": RESERVED["project"], "table": None,
         "homes": [".p8", "tests/project"], "files": [".gitignore", "README.md"]}]


def built_modules(package: str, pre: dict[str, str]) -> list[dict[str, object]]:
    """A built module owns its implementation folder and its test folder and nothing else. Its interface and its
    gating contract test belong to the design module contracts, so every file has exactly one module and the agent
    that builds a module cannot commit a change to its own contract. No pattern is written anywhere."""
    return [{"id": m, "name": m.capitalize(), "layer": "domain", "tier": None, "prefix": pre[m], "table": None,
             "homes": ["%s/%s/_impl" % (package, m), "tests/%s" % m], "files": []} for m in pre]


def draft_schematic(project: str, package: str, pre: dict[str, str]) -> dict[str, object]:
    """With modules, one building card for each. From a name alone, the founding cards."""
    cards = [{"id": m, "module": m, "title": "Build %s" % m, "surface": [m]} for m in pre]
    return {
        "name": project, "package": package, "about": ABOUT.replace("{pkg}", package),
        "status": "draft, not signed off",
        "modules": built_modules(package, pre) + design_modules(package, list(pre)),
        "arrows": [],
        "cards": cards or founding_cards(),
    }


def refuse_unclaimed(root: str) -> None:
    """Stop unless the card 4-schematic is in hand. Modules added before that would be committed by whichever founding
    card commits next, and 4-schematic would have nothing left to commit, so it could never close."""
    os.chdir(root)  # the record finds its project from the current folder
    from p8lib.record import read_card
    card = read_card("4-schematic")[1]
    if card is None or card.get("status") != "doing":
        sys.exit("p8 init: the modules are the work of the card 4-schematic, and nobody holds it. Nothing was changed. "
                 "Claim it first: p8 claim 4-schematic --agent <you>")


def add_modules(root: str, package: str, pre: dict[str, str]) -> None:
    """The fourth founding card: the modules join the schematic, and the card that writes their contracts is given
    them, so one agent holds every file of the contracts while they are written."""
    path = os.path.join(root, ".p8", "schematic.json")
    with open(path) as f:
        s = json.load(f)
    s["modules"] = built_modules(package, pre) + design_modules(package, list(pre))
    for c in s["cards"]:
        if c["id"] == "5-interfaces":
            c["surface"] = ["contracts"] + list(pre)
    put({path: json.dumps(s, indent=2) + "\n", **{p: t for p, t in code_files(root, package, pre).items() if not os.path.exists(p)}})
    print("added %d modules to .p8/schematic.json: %s" % (len(pre), ", ".join(pre)))
    print("next: add the arrows, run p8 check and p8 init-board, then commit the card 4-schematic with --leave-unowned.")


def write_settings(root: str, schematic: dict[str, object]) -> None:
    """The schematic, the skills and the rules that hold for any project. The settings come after, in settings_file."""
    write(os.path.join(root, ".p8", "schematic.json"), json.dumps(schematic, indent=2) + "\n")
    shutil.copytree(os.path.join(HOME, "skills"), os.path.join(root, ".p8", "skills"))
    shutil.copyfile(os.path.join(HERE, "p8_rules.json"), os.path.join(root, ".p8", "rules.json"))


def settings_file(root: str) -> None:
    """Every setting at its default, as the settings module declares them, so the file and p8 settings never differ.
    The settings module finds its project from the current folder, so it is asked once the schematic is there."""
    os.chdir(root)
    sys.path.insert(0, HERE)
    from p8lib.settings import defaults
    write(os.path.join(root, ".p8", "config.json"), json.dumps(defaults(), indent=2) + "\n")


def write_soft_contracts(root: str) -> bool:
    """The philosophy of P8 Build as it is signed off, taken from the copy of p8 that runs, and stubs for the
    language and the design. Says whether this copy carried the philosophy."""
    soft = os.path.join(root, ".p8", "contracts")
    ours = os.path.join(HOME, ".p8", "contracts", "philosophy.md")
    carried = os.path.exists(ours)
    write(os.path.join(soft, "philosophy.md"), (open(ours).read() if carried else NO_PHILOSOPHY) + OURS)
    write(os.path.join(soft, "language.md"), "# Language\n\nNot signed off. One word for one thing. List the words the product uses and the words it never uses.\n")
    write(os.path.join(soft, "design", "README.md"), "# Design language\n\nNot signed off. Put the HTML mockups here. A mockup is the contract.\n")
    return carried


def code_files(root: str, package: str, pre: dict[str, str]) -> dict[str, str]:
    """The package, the fakes and the tests, with one contract stub and one contract test for each module."""
    out: dict[str, str] = {}
    out[os.path.join(root, package, "__init__.py")] = ""
    out[os.path.join(root, package, "app.py")] = '"""The composition root. The join stage builds the parts here and passes each one what it depends on."""\n'
    out[os.path.join(root, "fakes", "__init__.py")] = '"""In-memory fakes, written from the contracts. Built code never imports this."""\n'
    out[os.path.join(root, "tests", "__init__.py")] = ""
    out[os.path.join(root, "tests", "util.py")] = UTIL.replace("{pkg}", package)
    out[os.path.join(root, "tests", "project", "__init__.py")] = ""
    out[os.path.join(root, "tests", "project", "test_schematic.py")] = PROJECT_TEST.replace("{pkg}", package)
    for m in pre:
        out[os.path.join(root, package, m, "__init__.py")] = ""
        out[os.path.join(root, package, m, "interface.py")] = INTERFACE.format(name=m.capitalize(), pkg=package, mod=m)
        out[os.path.join(root, "tests", m, "__init__.py")] = ""
        out[os.path.join(root, "tests", m, "test_contract.py")] = CONTRACT_TEST.format(name=m.capitalize(), mod=m, prefix=pre[m])
    return out



def files_there(root: str, package: str) -> set[str]:
    """The files in the places init writes to. Read before and after it writes, the difference is what it wrote, and
    nothing else in the folder is walked, however much work lies there."""
    found = {f for f in (".gitignore", "README.md") if os.path.exists(os.path.join(root, f))}
    for top in (".p8", package, "fakes", "tests"):
        for at, _, names in os.walk(os.path.join(root, top)):
            found |= {os.path.relpath(os.path.join(at, n), root) for n in names}
    return found


def first_commit(root: str, wrote: list[str]) -> None:
    """Commit the files init wrote and no other, each by its name, then name what was in the folder before."""
    subprocess.run(["git", "--literal-pathspecs", "add", "-f", "--pathspec-from-file=-", "--pathspec-file-nul"], cwd=root, check=True,
                   input="\0".join(wrote), text=True)
    subject = "project: %s starts as p8 init made it, with its founding on the board" % os.path.basename(root)
    first = subprocess.run(["git", "commit", "-q", "-m", subject], cwd=root, capture_output=True, text=True)
    if first.returncode:
        print("p8 init: the first commit could not be made (%s). What init wrote is staged. Commit it before the first card: git commit -m \"project: the start\""
              % (first.stderr.strip().splitlines() or ["git said nothing"])[-1])
    seen = subprocess.run(["git", "status", "--porcelain", "-z"], cwd=root, capture_output=True, text=True).stdout.split("\0")
    left = [f[3:] for f in seen if f.startswith("?? ")]
    if left:
        print("p8 init: left alone and not committed, because it was here before: %s%s. p8 commit stops at a file in no module, "
              "so name what is not part of the project in .gitignore."
              % (", ".join(left[:8]), " and %d more" % (len(left) - 8) if len(left) > 8 else ""))


def start_board(root: str, founding: bool, package: str, before: set[str]) -> None:
    """Make the folder a Git repository if it is not inside one, then open the board and install the push guard.
    A project started from a name alone in a repository of its own gets its first commit here, so the first
    founding card starts from a clean trunk. What was in the folder before init is never part of that commit."""
    inside = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=root, capture_output=True, text=True)
    if inside.returncode:
        subprocess.run(["git", "init", "-q", "-b", "main"], cwd=root, check=True)
    settings_file(root)
    wrote = sorted(files_there(root, package) - before)
    subprocess.run([sys.executable, os.path.join(HERE, "p8.py"), "init-board"], cwd=root, check=True)
    subprocess.run([sys.executable, os.path.join(HERE, "p8.py"), "guard"], cwd=root, check=True)
    if founding and inside.returncode:
        first_commit(root, wrote)
    elif founding:
        print("p8 init: this folder is inside a Git repository that was here before. Commit what init wrote before the first card, and nothing else: "
              "git add %s && git commit" % " ".join([".p8"] + [shlex.quote(f) for f in wrote if not f.startswith(".p8/")]))


def missing_on_this_machine(carried: bool) -> list[str]:
    """What the first build would fail on, said now: the philosophy the package should carry, and pytest in the
    python3 that verify.commands and the build run the project's tests with."""
    out: list[str] = []
    if not carried:
        out.append("p8 init: this copy of p8 does not carry the philosophy of P8 Build. .p8/contracts/philosophy.md says so and is not signed off.")
    if not shutil.which("python3"):
        out.append("p8 init: there is no python3 on your PATH. p8 commit and p8b build run this project's tests with it.")
    elif subprocess.run(["python3", "-c", "import pytest"], capture_output=True).returncode:
        out.append("p8 init: the python3 on your PATH (%s) has no pytest. p8 commit and p8b build run this project's tests with it "
                   "and will fail until it is there. Install it: python3 -m pip install pytest" % shutil.which("python3"))
    return out


def main(argv: list[str]) -> None:
    root, package, mods, adding = arguments(argv)
    pre = prefixes(mods)
    if adding:
        refuse_unclaimed(root)
        return add_modules(root, package, pre)
    os.makedirs(root, exist_ok=True)
    before = files_there(root, package)
    project = os.path.basename(root)
    write_settings(root, draft_schematic(project, package, pre))
    carried = write_soft_contracts(root)
    for path, text in code_files(root, package, pre).items():
        write(path, text)
    write(os.path.join(root, ".gitignore"), IGNORED)
    write(os.path.join(root, "README.md"), README.format(project=project, pkg=package))
    start_board(root, not mods, package, before)
    print("project %s is ready in %s" % (project, root))
    if mods:
        print("next: fill in the contracts under %s/, add the arrows to .p8/schematic.json, then commit the design." % package)
    else:
        print("next: p8 board lists the founding cards, in order. Start with: p8 claim 1-brief --agent <your name>")
        print("      The claim prints what the card says: what to do, its rule and what closes it.")
    for line in missing_on_this_machine(carried):
        print(line)


if __name__ == "__main__":
    main(sys.argv[1:])
