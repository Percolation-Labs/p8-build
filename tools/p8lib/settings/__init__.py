"""The choices a team makes. Skills read them, the tool enforces them, and the core says what each means, for p8 settings."""
from __future__ import annotations

import json, os, sys
from typing import Callable

from p8lib.gitio import Args, Json, ROOT
from p8lib.record import event

Put = Callable[[str, bytes], None]   # given a path and what the file must hold, put it into the shared folder whole, in one step

PUT: list[Put] = []   # how a file this module writes reaches the shared folder. The delivery module registers the one
# way of putting a finished file, because the settings cannot call a module that already reads them [TOOL-11].

NUMBER = "a whole number"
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

PARAMS: dict[str, tuple[Json, Json]] = {  # each default, and the choices: a closed list, or the kind of value in words
    "delivery.pull_requests": (True, [True, False]),
    "delivery.merge": ("rebase", ["rebase", "merge"]),
    "testing.mode": ("after-interfaces", ["after-interfaces", "as-you-go"]),
    "testing.local_budget_secs": (60, NUMBER),
    "testing.story_budget_secs": (20, NUMBER),
    "testing.cap_per_surface": (6, NUMBER),
    "verify.commands": (["python3 -B -m pytest -q -p no:cacheprovider tests"], COMMANDS),
    "verify.mode": ("surface", ["strict", "surface", "lucky"]),
    "verify.on_commit": (True, [True, False]),
    "edit.in_place": ("refuse", ["refuse", "flag"]),
    "quality.typed": (True, [True, False]),
    "quality.max_function_lines": (40, NUMBER),
    "quality.max_branches": (10, NUMBER),
    "quality.max_file_lines": (300, NUMBER),
    "quality.uncapped_kinds": (["json", "lock"], KINDS),
    "verification.agent": (True, [True, False]),
    "flow.agents": (cores(), NUMBER),
    "flow.card_minutes": (10, NUMBER),
    "flow.quiet_minutes": (10, NUMBER),
    "flow.max_open_cards": (20, NUMBER),
    "flow.max_open_needs": (30, NUMBER),
    "process.max_rules": (25, NUMBER),
    "process.max_skills": (12, NUMBER),
    "process.max_philosophy_lines": (100, NUMBER),
    "process.max_skill_lines": (60, NUMBER),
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
    choices = PARAMS[key][1]
    if not allowed(value, choices):
        sys.exit("p8: setting %s is %r. It must be %s." % (key, value, " or ".join(json.dumps(c) for c in choices) if isinstance(choices, list) else choices))

def setting(key: str, root: str | None = None) -> Json:
    """The value of one setting, or its default. A value outside the choices stops the tool."""
    group, name = key.split(".")
    value = raw_config(root).get(group, {}).get(name, PARAMS[key][0])
    require_allowed(key, value)
    return value

def verify_mode() -> str:
    """The verify.mode the project set."""
    return setting("verify.mode")

def defaults() -> dict[str, dict[str, Json]]:
    """The settings file of a new project: every setting at its default, grouped as .p8/config.json is written."""
    out: dict[str, dict[str, Json]] = {}
    for key, (default, _) in PARAMS.items():
        group, name = key.split(".")
        out.setdefault(group, {})[name] = default
    return out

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
