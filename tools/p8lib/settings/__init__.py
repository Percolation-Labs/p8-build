"""The choices a team makes. Skills read them, the tool enforces them."""
from __future__ import annotations

import json, os, sys
from typing import Callable

from p8lib.gitio import Args, Json, ROOT
from p8lib.record import event
from p8lib.settings.watchdog import looked, seen, told

Put = Callable[[str, bytes], None]   # given a path and what the file must hold, put it into the shared folder whole, in one step

PUT: list[Put] = []   # how a file this module writes reaches the shared folder. The delivery module registers the one
# way of putting a finished file, because the settings cannot call a module that already reads them [TOOL-11].

COMMANDS = "a list of shell commands"
FILE_KINDS: list[str] = ["json", "lock"]  # the closed list of kinds of file that may be left out of the cap on lines
KINDS = "a list of kinds of file, each one of: " + ", ".join(FILE_KINDS)
def cores() -> int:
    """How many agents this machine can serve at once: the processors its own process may run on, which is what the
    operating system will actually give the agents, and never fewer than one. Nobody else counts them."""
    try:
        return max(1, len(os.sched_getaffinity(0)))
    except AttributeError:
        return max(1, os.cpu_count() or 1)

PARAMS: dict[str, dict[str, Json]] = {
    "delivery.pull_requests": {"default": True, "choices": [True, False],
        "means": "true: work reaches main on origin only through a pull request written as an ADR. false: push straight to main.",
        "enforced": "a pre-push hook refuses a push to main, and p8 pr refuses a pull request without the ADR sections"},
    "delivery.merge": {"default": "rebase", "choices": ["rebase", "merge"],
        "means": "rebase: a pull request lands as its own commits replayed on main, so history is one line and every spec commit survives. merge: it lands under a merge commit. Squashing is not offered because it destroys the clauses in the commits.",
        "enforced": "p8 follow brings the workspace in step after either kind and refuses a main it cannot match to the work it delivered"},
    "testing.mode": {"default": "after-interfaces", "choices": ["after-interfaces", "as-you-go"],
        "means": "after-interfaces: no gating tests until the schematic is proven at its interfaces, then harden where there is risk. as-you-go: gating tests may be added while building.",
        "enforced": "a gating test and a contract belong to their module, so p8 commit takes a change to either only from the holder of a card on that module, and p8 check holds the cap"},
    "testing.local_budget_secs": {"default": 60, "choices": "a whole number",
        "means": "the longest the project's tests may take on a contributor's own machine. Local verification is the contributor's job, so it has to be quick.",
        "enforced": "p8 commit and p8 verify refuse a commit over the budget that costs a fifth more than the trunk before it, and p8 board prints a fault line while the trunk itself is over"},
    "testing.story_budget_secs": {"default": 20, "choices": "a whole number",
        "means": "the most processor seconds one test file may cost when a clean copy runs it. A commit pays for every story it owes, so a story that grows slow makes every commit slow; it is caught on the commit that made it so, not when the commits are",
        "enforced": "p8 commit and p8 verify fail a run in which a test file cost more, and name each such file with its seconds. It is judged where the run is traced, on Python 3.12 and later"},
    "testing.cap_per_surface": {"default": 6, "choices": "a whole number",
        "means": "how many tests may gate one surface. A test gates the module whose home folder it sits in",
        "enforced": "p8 check fails every module with more tracked tests than the cap, wherever its tests are kept"},
    "verify.commands": {"default": ["python3 -B -m pytest -q -p no:cacheprovider tests"], "choices": COMMANDS,
        "means": "what verification runs for this project, each in the project's folder of a clean copy of the committed work",
        "enforced": "p8 verify and p8 commit run every command, and one that fails means the work is not verified"},
    "verify.mode": {"default": "surface", "choices": ["strict", "surface", "lucky"],
        "means": "how much a commit and a delivery spend before the trunk build, which runs everything. strict: both run every command of verify.commands. surface: a commit runs the tests of the modules it touched, a delivery those and the tests of the modules one arrow away that use them, and a test that passed on the same content is not run again. lucky: a commit runs only the schematic check, a delivery the tests of the modules it touched",
        "enforced": "p8 commit, p8 verify and p8 pr choose what to run by it, and say what they ran and what stood already"},
    "watchdog.escapes": {"default": 2, "choices": "a whole number",
        "means": "how many escapes in watchdog.window_hours step verify.mode one level stricter. An escape is a break the trunk build traced to a commit verified under surface or lucky",
        "enforced": "the next run that asks which verify.mode is in force records each escape with a need on the schematic, steps the mode, says why on the board and wakes the coordinator"},
    "watchdog.window_hours": {"default": 24, "choices": "a whole number",
        "means": "how far back escapes are counted", "enforced": "the watchdog, and p8 status shows the count"},
    "watchdog.red_minutes": {"default": 60, "choices": "a whole number",
        "means": "how long the trunk may stay red before verify.mode steps one level stricter by itself",
        "enforced": "the watchdog, and p8 status shows the minutes since the trunk was last green"},
    "verify.on_commit": {"default": True, "choices": [True, False],
        "means": "true: every commit made through p8 commit is checked from a clean copy of itself and taken back if that fails",
        "enforced": "p8 commit, unless it is given --no-verify"},
    "edit.in_place": {"default": "refuse", "choices": ["refuse", "flag"],
        "means": "refuse: p8 commit takes only files that were put, and names p8 open and p8 put for the rest. flag: a file changed in the shared folder without p8 put is a fault line on the board, and its holder's commit says so and still takes it",
        "enforced": "p8 commit, and p8 board and p8 status print the fault line"},
    "quality.typed": {"default": True, "choices": [True, False],
        "means": "every function has a type on each parameter and on its return",
        "enforced": "p8 check fails an untyped function"},
    "quality.max_function_lines": {"default": 40, "choices": "a whole number",
        "means": "the longest a function may be", "enforced": "p8 check"},
    "quality.max_branches": {"default": 10, "choices": "a whole number",
        "means": "the most branches a function may have", "enforced": "p8 check"},
    "quality.max_file_lines": {"default": 300, "choices": "a whole number",
        "means": "the longest a file may be: code, a page, a document, any text. Small files let several agents work at once, and one big file is a queue",
        "enforced": "p8 check fails every tracked text file over the cap, except the kinds in quality.uncapped_kinds"},
    "quality.uncapped_kinds": {"default": ["json", "lock"], "choices": KINDS,
        "means": "the kinds of file the cap on lines leaves out, because a tool writes them as data and nobody splits them by hand. An empty list caps every text file",
        "enforced": "p8 check reads it, and p8 set refuses a kind outside the closed list"},
    "verification.agent": {"default": True, "choices": [True, False],
        "means": "true: one agent writes no code and judges the project against .p8/rules.json, reporting what it observes. false: no verifier is started, and the machine rules are still there to run",
        "enforced": "whoever starts the agents reads it before starting a verifier (skills/verifier.md). The tool's own checks run either way"},
    "flow.agents": {"default": cores(), "choices": "a whole number",
        "means": "how many agents may work on this project at once. Its default is the number of processors this machine can give them, read when the project is made, because more agents than that share the machine and every wall-clock figure reads as slow code",
        "enforced": "p8 status says the machine's processors and how many agents are working, and prints a fault line when more are working than the machine can serve"},
    "flow.card_minutes": {"default": 10, "choices": "a whole number",
        "means": "how many minutes a card may stay in one agent's hands, and a need may wait unclaimed. A card over it is cut smaller and owes a postmortem",
        "enforced": "p8 board prints a fault line for every card in hand and every need unclaimed past it, and the verifier judges it as rule R20"},
    "flow.quiet_minutes": {"default": 10, "choices": "a whole number",
        "means": "how many minutes an agent may give no sign on its card (an event, a flash on p8-now, or a beat a long command gives) before it counts as stopped: its file and contract leases free for the next agent that asks, and the files it put stay kept under its card for whoever takes it over. A step declared with p8 progress --minutes holds the leases until it has passed, up to flow.step_cap_minutes",
        "enforced": "the lease decision of p8b (claim, open, put) frees a quiet holder's leases at the next ask, and a refusal says when they run out"},
    "flow.max_open_cards": {"default": 20, "choices": "a whole number",
        "means": "how many cards may be open on the board with no agent on them. A card in hand, a parked one and the founding cards are not counted. At the cap nothing new is cut until a batch is done or parked with its reason",
        "enforced": "p8 cut refuses a new card at the cap and names the batch to deal with first"},
    "flow.max_open_needs": {"default": 30, "choices": "a whole number",
        "means": "how many needs may wait with nobody having taken them, the count p8 needs and p8 status print. At the cap nothing new is cut until a batch is answered, refused with its reason, or merged into one card",
        "enforced": "p8 cut refuses a new card at the cap and names the batch to deal with first. p8 take is never refused for it, so needs can always be put on a card"},
    "process.max_rules": {"default": 25, "choices": "a whole number",
        "means": "the most rules .p8/rules.json may hold. At the cap a new rule replaces or merges with one that never caught anything",
        "enforced": "rule R22, a machine rule the verifier runs"},
    "process.max_skills": {"default": 12, "choices": "a whole number",
        "means": "the most skills the project may have, counted as the files directly in skills/. Language packs are not counted",
        "enforced": "rule R22, a machine rule the verifier runs"},
    "process.max_philosophy_lines": {"default": 100, "choices": "a whole number",
        "means": "the longest .p8/contracts/philosophy.md may be, in lines. It is the one statement of what the project believes that a person can read whole and trust, so it stays big enough and no bigger",
        "enforced": "rule R22, a machine rule the verifier runs"},
    "process.max_skill_lines": {"default": 60, "choices": "a whole number",
        "means": "the longest a skill may be, in lines. A skill at the cap says less or hands a part to another skill",
        "enforced": "rule R22, a machine rule the verifier runs"},
}

def config_path(root: str | None = None) -> str:
    """Where the settings of a project are kept."""
    return os.path.join(root or ROOT, ".p8", "config.json")

def raw_config(root: str | None = None) -> Json:
    """The settings file as it is written, or nothing if the project has none."""
    p = config_path(root)
    return json.load(open(p)) if os.path.exists(p) else {}

def allowed(value: Json, choices: Json) -> bool:
    """Whether a value is one a setting may take: one of a closed list, a list of kinds of file, a list of commands,
    or a whole number above zero."""
    if isinstance(choices, list):
        return value in choices
    if choices == KINDS:
        return isinstance(value, list) and all(k in FILE_KINDS for k in value)
    if choices == COMMANDS:
        return isinstance(value, list) and all(isinstance(c, str) and c.strip() for c in value)
    return isinstance(value, int) and not isinstance(value, bool) and value > 0

def require_allowed(key: str, value: Json) -> None:
    """Stop the tool if a value is not one the setting may take."""
    choices = PARAMS[key]["choices"]
    if not allowed(value, choices):
        sys.exit("p8: setting %s is %r. It must be %s." % (key, value, " or ".join(json.dumps(c) for c in choices) if isinstance(choices, list) else choices))

def setting(key: str, root: str | None = None) -> Json:
    """The value of one setting, or its default. A value outside the choices stops the tool."""
    group, name = key.split(".")
    value = raw_config(root).get(group, {}).get(name, PARAMS[key]["default"])
    require_allowed(key, value)
    return value

def verify_mode() -> str:
    """The verify.mode in force: the setting, or the stricter mode the watchdog stepped to when luck stopped paying.
    Asking is when the watchdog looks at the trunk builds, so every run that chooses what to verify sees a loop of
    escapes as soon as a trunk build has recorded it."""
    return looked(setting("verify.mode"), setting("watchdog.escapes"), setting("watchdog.window_hours"), setting("watchdog.red_minutes")).mode

def watch_line(now: float) -> str:
    """What p8 status says of luck: the mode in force, the escapes in the window and the time since green. It reads
    and records nothing, so a status never steps the mode."""
    cfg = setting("verify.mode"), setting("watchdog.escapes"), setting("watchdog.window_hours")
    w = seen(cfg[0], cfg[1], cfg[2], setting("watchdog.red_minutes"), now).watch
    return told(w, cfg[0], cfg[1], cfg[2], now)

def defaults() -> dict[str, dict[str, Json]]:
    """The settings file of a new project: every setting at its default, grouped as .p8/config.json is written."""
    out: dict[str, dict[str, Json]] = {}
    for key, p in PARAMS.items():
        group, name = key.split(".")
        out.setdefault(group, {})[name] = p["default"]
    return out

def cmd_settings(a: Args) -> None:
    """Every setting with its value, what it means and what enforces it."""
    for key, p in PARAMS.items():
        print("%s = %s" % (key, json.dumps(setting(key))))
        print("    %s" % p["means"])
        print("    enforced by: %s" % p["enforced"])

def put_config(cfg: Json) -> None:
    """Put the settings file into the shared folder the way every other finished file is put: whole, in one step, and
    recorded against the card that holds it. A setting written in place leaves the one card that asked for it unable
    to commit it where edit.in_place is refuse, so p8 set would contradict the project it is setting up."""
    if not PUT:
        sys.exit("p8: nothing registered how a finished file is put, so no setting was written.")
    PUT[-1](config_path(), (json.dumps(cfg, indent=2) + "\n").encode())

def cmd_set(a: Args) -> None:
    """Change one setting. A value outside its choices stops the tool and leaves the settings file as it was. The new
    file is put into the shared folder in one step, as a finished file of whichever card holds it, so the card that
    asked for the setting commits it and nothing records it as an edit made in place."""
    if a.key not in PARAMS:
        sys.exit("p8: no such setting. Known settings: " + ", ".join(PARAMS))
    try:
        value = json.loads(a.value)
    except ValueError:
        value = a.value
    require_allowed(a.key, value)  # before anything is written, so a refused value never reaches the file
    cfg = raw_config()
    group, name = a.key.split(".")
    cfg.setdefault(group, {})[name] = value
    put_config(cfg)
    event("setting", key=a.key, value=a.value)  # as it was typed: the type Event says a string, whatever the setting holds
    print("%s = %s. Commit .p8/config.json so every agent sees it." % (a.key, json.dumps(value)))
