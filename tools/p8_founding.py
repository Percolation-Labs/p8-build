"""The founding of a project, as the first cards on its board: brief, settings, soft contracts, schematic,
interfaces, the person's acceptance, first cards. Each card says what to do and what closes it, so nobody has to
be told how to use the system. The acceptance of each is that the next becomes possible. The sixth is the one
place where work stops for a person: no later card is claimed before the founding is accepted by name."""
import json, os, re, subprocess, sys, time

Card = dict[str, object]

RULE = ("One commit closes this step, and it changes a real file. The reasoning, what was read, the references and what was turned "
        "down go in the message of that commit, under its first line. Never an empty commit: a rebase drops it. Each statement the "
        "project must now keep is a line in the message: Clause: <ID>: <text>.")

EDIT = ("A file you write by hand is edited through the tool: p8 open <card> <path> --agent <you> says where its copy is, you edit "
        "the copy, and p8 put <card> --agent <you> puts it into the project. A file a p8 command writes needs neither.")

STEPS: list[tuple[str, str, list[str], str]] = [
    ("brief", "Say what is being built, in the person's own words", [
        "Write what is being built as the first paragraph of README.md, in the words of the person who asked for it: what it is "
        "and who it is for. Keep README.md short. Leave the rest of it as it is."],
     "anyone who opens README.md can say what the project is, so the settings can be chosen for it"),
    ("settings", "See our defaults and change the few settings you care about", [
        "p8 settings prints every setting with its default, what it means and what enforces it.",
        "Change one with: p8 set <key> <value>. It rewrites .p8/config.json. Change only what this team would do differently.",
        "If every default suits the project, say so as the second paragraph of README.md: \"Settings: the P8 Build defaults.\""],
     "p8 settings shows what this team chose, so the contracts are written under known rules"),
    ("soft-contracts", "Write what the project believes, the words it uses and what it looks like", [
        ".p8/contracts/philosophy.md is the philosophy of P8 Build, signed off. Read its section \"First\". Under \"## This project\" "
        "at its end, write what this project believes and what it refuses, as short statements an agent can decide from.",
        ".p8/contracts/language.md: one word for one thing. List the words the product uses and the words it never uses.",
        "If the product has a face, its design language (.p8/contracts/design/README.md) and its design specs (HTML mockups beside "
        "it) are sister contracts of the philosophy and are signed off with it. A mockup is the contract. If it has no face, say so there.",
        "Research feeds this step. What was read and what was turned down goes in the commit message.",
        "Replace each \"Not signed off.\" with \"Signed off by <person> on <date>.\" when the person agrees.",
        "A decision with nothing to commit is not a decision. Every decision changes a contract: a belief or a refusal here, the "
        "language, a setting, the schematic or an interface. There is no log of decisions, and Git keeps the reasons in the commit."],
     "an agent can decide from the three files without asking, so the modules can be drawn"),
    ("schematic", "Draw the modules, the arrows between them and who owns each file", [
        "Decide the modules: the few parts the product is made of, each small enough for one agent.",
        "p8 init . --modules <a,b,c> adds them to .p8/schematic.json, each with its two folders and its contract stub, and gives "
        "the card 5-interfaces those modules. No pattern is written anywhere: every file has exactly one module.",
        "Add the arrows by hand in .p8/schematic.json: \"arrows\": [[\"orders\", \"store\"]] says orders may use store. Nothing may "
        "import across a missing arrow.",
        "p8 check must answer: schematic and imports agree. Then p8 init-board, so the board follows the schematic.",
        "Commit with --leave-unowned: this commit is the schematic alone. The stubs init wrote belong to the next card."],
     "p8 who <path> names one module for every file, so each contract has a home"),
    ("interfaces", "Write the hard contracts: an interface, a fake and a contract test for each module", [
        "For each module, write <package>/<module>/interface.py: a typing.Protocol with the operations the module offers, typed, "
        "and the signature of build() in its docstring.",
        "Write a fake for each in fakes/, from the contract alone.",
        "Write tests/<module>/test_contract.py: each test's docstring starts with the id of the clause it tests. Use real() from "
        "tests/util.py, so a module that is not built yet is skipped, not failed.",
        "Each operation is one line in the commit message: Clause: <PREFIX>-<n>: <text>. The prefix of each module is in the schematic."],
     "an agent can build one module against the others' contracts and fakes, so the work can be cut into cards"),
    ("acceptance", "The person accepts the founding, by name", [
        "This is the one place where work stops for a person. Time spent here is what lets agents work alone afterwards and "
        "the project still come out the way the person wants. After it, agents never wait again.",
        "p8 init . --accept shows in one screen what is being accepted: the brief, each setting that differs from our default, "
        "the beliefs and refusals, the language, the modules and arrows, and the interfaces. The person reads it.",
        "If something is wrong, change that contract now and show the screen again. After acceptance a change costs cards.",
        "When the person agrees: p8 init . --accept \"<their name>\". It writes \"Signed off by <name> on <date>\" as the status "
        "of .p8/schematic.json and says it on the record. No card after this one can be claimed before that.",
        "After the commit below, the founding is delivered as the first pull request, and its description carries the main "
        "decisions, so the first chapter of the book is the founding: p8 pr founding --title \"ADR: the founding of <project>\" "
        "--body <file>, where the file has text under ## Context, ## Decision, ## Consequences and ## Alternatives rejected. "
        "It needs an origin: git remote add origin <address>. With no origin yet, do this when there is one."],
     "the schematic names who signed it off and when, so the building cards can be cut and claimed"),
    ("first-cards", "Cut the first building cards from the schematic", [
        "Add one card for each piece of work to \"cards\" in .p8/schematic.json, after the founding cards: "
        "{\"id\": \"store\", \"module\": \"store\", \"title\": \"Build store\", \"surface\": [\"store\"]}. The surface is the modules "
        "the card may change. A card should take about flow.card_minutes.",
        "p8 init-board opens them on the board. Commit the schematic.",
        "Then agents take the cards: p8 claim <card> --agent <name>, build in <package>/<module>/_impl/__init__.py with a typed "
        "build(), p8 commit, p8 done. p8b build builds the trunk."],
     "p8 board shows building cards that are open, and an agent can claim one"),
]


def founding_cards() -> list[Card]:
    """The six cards, in order. Each one is worked like any card: claim, one commit, done. All of them test the
    project module, because the modules they bring do not exist yet."""
    cards: list[Card] = []
    for n, (name, title, do, accept) in enumerate(STEPS, 1):
        cid = "%d-%s" % (n, name)
        cards.append({
            "id": cid, "module": "project", "title": title, "surface": ["contracts"] if name == "interfaces" else ["project"],
            "do": ["p8 claim %s --agent <you>" % cid, EDIT.replace("<card>", cid)] + do
                  + ["p8 commit %s --agent <you> -m \"<what is now true, in one line>\n\n<the reasoning>\nClause: <ID>: <text>\"" % cid,
                     "p8 done %s --agent <you>" % cid],
            "rule": RULE, "accept": "Done when " + accept + "."})
    return cards


def is_founding(cards: list[Card]) -> bool:
    """Whether these are the cards of a project started from a name alone, before its building cards were cut."""
    return [c["id"] for c in cards] == [c["id"] for c in founding_cards()]


def read(root: str, *path: str) -> str:
    """A file of the project as text, or nothing when it is not there."""
    p = os.path.join(root, *path)
    return open(p).read() if os.path.exists(p) else ""


def soft_screen(root: str) -> list[str]:
    """The settings that differ from our defaults, the project's beliefs and refusals, and its language."""
    from p8lib.settings import defaults
    ours, mine = defaults(), json.loads(read(root, ".p8", "config.json") or "{}")
    differ = ["%s.%s = %s (ours: %s)" % (g, k, json.dumps(v), json.dumps(ours.get(g, {}).get(k)))
              for g in mine for k, v in mine[g].items() if ours.get(g, {}).get(k) != v]
    beliefs = read(root, ".p8", "contracts", "philosophy.md").split("## This project")[-1].strip().splitlines()
    words = [l for l in read(root, ".p8", "contracts", "language.md").splitlines()[1:] if l.strip()]
    return (["Settings that differ from the P8 Build defaults"] + ["  " + d for d in differ or ["none"]]
            + ["", "Beliefs and refusals (.p8/contracts/philosophy.md, This project)"] + ["  " + l for l in beliefs]
            + ["", "Language (.p8/contracts/language.md)"] + ["  " + l for l in words])


def screen(root: str) -> list[str]:
    """What the person accepts, in one screen: the brief, the settings that differ from our defaults, the beliefs and
    refusals, the language, the modules and arrows, and the operations of each interface."""
    s = json.loads(read(root, ".p8", "schematic.json"))
    paras = [p for p in read(root, "README.md").split("\n\n") if p.strip() and not p.startswith("#")]
    built = [m["id"] for m in s["modules"] if m["layer"] not in ("group", "composition")]
    faces = ["  %s: %s" % (m, "; ".join(o.rstrip(":") for o in re.findall(r"^    def (\w+\(.*)$", read(root, s["package"], m, "interface.py"), re.M))
                           or "no operation yet") for m in built]
    return (["THE FOUNDING OF %s" % s["name"].upper(), "", "Brief", "  " + (paras[0].strip() if paras else "(README.md has no first paragraph)"), ""]
            + soft_screen(root)
            + ["", "Modules: " + (", ".join(built) or "none yet"), "Arrows:  " + (", ".join("%s uses %s" % (a, b) for a, b in s["arrows"]) or "none"),
               "", "Interfaces"] + faces + ["", "Status: " + s["status"]])


def accept(root: str, name: str, tool: str) -> None:
    """Show the founding. With a name, record that this person accepts it: the schematic's status says who and when,
    and the record carries a message of kind accepted. The card 6-acceptance commits the schematic."""
    os.chdir(root)
    print("\n".join(screen(root)))
    if not name:
        print("\nTo accept it: p8 init . --accept \"<your name>\"")
        return
    path = os.path.join(root, ".p8", "schematic.json")
    s = json.loads(read(root, ".p8", "schematic.json"))
    if len(s["modules"]) <= 3:
        sys.exit("p8 init: there are no modules yet, so there is nothing to accept. The cards 4-schematic and 5-interfaces come first.")
    s["status"] = "Signed off by %s on %s" % (name, time.strftime("%Y-%m-%d"))
    with open(path, "w") as f:
        f.write(json.dumps(s, indent=2) + "\n")
    subprocess.run([sys.executable, tool, "say", "accepted", "--agent", name, "--card", "6-acceptance",
                    "--text", "%s accepts the founding of %s" % (name, s["name"])], cwd=root, check=True, capture_output=True)
    print("\n%s. It is on the record. Commit it: p8 commit 6-acceptance --agent <you> -m \"project: %s accepts the founding\"" % (s["status"], name))


def gate(argv: list[str]) -> None:
    """Refuse the claim of a card that comes after the acceptance while the founding is not signed off. A project
    that was not started from a name alone has no founding cards and is never stopped here."""
    d = os.getcwd()
    while not os.path.exists(os.path.join(d, ".p8", "schematic.json")) and os.path.dirname(d) != d:
        d = os.path.dirname(d)
    text = read(d, ".p8", "schematic.json")
    if len(argv) < 2 or argv[0] != "claim" or not text:
        return
    s = json.loads(text)
    before = [c["id"] for c in founding_cards()][:6]
    founded = bool(s["cards"]) and s["cards"][0].get("id") == before[0]
    asked = [a for i, a in enumerate(argv) if i and not a.startswith("-") and argv[i - 1] != "--agent"]
    if founded and asked and asked[0] not in before and not s["status"].startswith("Signed off"):
        sys.exit("p8: the founding of %s is not accepted yet, so %s cannot be claimed. The person accepts it at the card 6-acceptance: "
                 "p8 init . --accept shows what they accept." % (s["name"], asked[0]))
