"""The choices a team makes. Skills read them, the tool enforces them."""
from __future__ import annotations

import json, os, sys

from p8lib.gitio import Args, Json, ROOT
from p8lib.record import event

PARAMS: dict[str, dict[str, Json]] = {
    "delivery.pull_requests": {"default": True, "choices": [True, False],
        "means": "true: work reaches main on origin only through a pull request written as an ADR. false: push straight to main.",
        "enforced": "a pre-push hook refuses a push to main, and p8 pr refuses a pull request without the ADR sections"},
    "delivery.merge": {"default": "rebase", "choices": ["rebase", "merge"],
        "means": "rebase: a pull request lands as its own commits replayed on main, so history is one line and every spec commit survives. merge: it lands under a merge commit. Squashing is not offered because it destroys the clauses in the commits.",
        "enforced": "p8 follow brings the workspace in step after either kind and refuses a main it cannot match to the work it delivered"},
    "testing.mode": {"default": "after-interfaces", "choices": ["after-interfaces", "as-you-go"],
        "means": "after-interfaces: no gating tests until the schematic is proven at its interfaces, then harden where there is risk. as-you-go: gating tests may be added while building.",
        "enforced": "boxes keep gating tests out of an agent's reach, and p8 check holds the cap"},
    "testing.local_budget_secs": {"default": 60, "choices": "a whole number",
        "means": "the longest the project's tests may take on a contributor's own machine. Local verification is the contributor's job, so it has to be quick.",
        "enforced": "p8 verify fails over the budget, and p8 pr refuses work that was not verified"},
    "testing.cap_per_surface": {"default": 6, "choices": "a whole number",
        "means": "how many tests may gate one surface",
        "enforced": "p8 check fails a surface over the cap"},
    "quality.typed": {"default": True, "choices": [True, False],
        "means": "every function has a type on each parameter and on its return",
        "enforced": "p8 check fails an untyped function"},
    "quality.max_function_lines": {"default": 40, "choices": "a whole number",
        "means": "the longest a function may be", "enforced": "p8 check"},
    "quality.max_branches": {"default": 10, "choices": "a whole number",
        "means": "the most branches a function may have", "enforced": "p8 check"},
    "quality.max_file_lines": {"default": 300, "choices": "a whole number",
        "means": "the longest a source file may be. Small files let several agents work at once, and one big file is a queue",
        "enforced": "p8 check fails a source file over the cap"},
}

def config_path(root: str | None = None) -> str:
    """Where the settings of a project are kept."""
    return os.path.join(root or ROOT, ".p8", "config.json")

def raw_config(root: str | None = None) -> Json:
    """The settings file as it is written, or nothing if the project has none."""
    p = config_path(root)
    return json.load(open(p)) if os.path.exists(p) else {}

def setting(key: str, root: str | None = None) -> Json:
    """The value of one setting, or its default. A value outside the choices stops the tool."""
    group, name = key.split(".")
    value = raw_config(root).get(group, {}).get(name, PARAMS[key]["default"])
    choices = PARAMS[key]["choices"]
    ok = value in choices if isinstance(choices, list) else (isinstance(value, int) and not isinstance(value, bool) and value > 0)
    if not ok:
        sys.exit("p8: setting %s is %r. It must be %s." % (key, value, " or ".join(json.dumps(c) for c in choices) if isinstance(choices, list) else choices))
    return value

def cmd_settings(a: Args) -> None:
    """Every setting with its value, what it means and what enforces it."""
    for key, p in PARAMS.items():
        print("%s = %s" % (key, json.dumps(setting(key))))
        print("    %s" % p["means"])
        print("    enforced by: %s" % p["enforced"])

def cmd_set(a: Args) -> None:
    """Change one setting. A value outside its choices stops the tool."""
    if a.key not in PARAMS:
        sys.exit("p8: no such setting. Known settings: " + ", ".join(PARAMS))
    try:
        value = json.loads(a.value)
    except ValueError:
        value = a.value
    cfg = raw_config()
    group, name = a.key.split(".")
    cfg.setdefault(group, {})[name] = value
    with open(config_path(), "w") as f:
        f.write(json.dumps(cfg, indent=2) + "\n")
    setting(a.key)  # stops here if the value is not one of the choices
    event("setting", key=a.key, value=value)
    print("%s = %s. Commit .p8/config.json so every agent sees it." % (a.key, json.dumps(value)))
