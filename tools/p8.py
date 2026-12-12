#!/usr/bin/env python3
"""p8: a v0 stand-in for the P8 Build core, written in Python so the process can be tried today.

State lives in Git. Clauses are lines in commit messages on the trunk. The board is the branch p8-board:
one file per card and one commit per event, so any clone on any device sees the same board.
"""
from __future__ import annotations

import argparse, ast, fcntl, fnmatch, json, os, re, subprocess, sys, tempfile, time
from dataclasses import dataclass
from typing import Any, Callable, Union

Json = Any                      # a value read from JSON: the schematic, the settings, a card or an event
Card = dict[str, Json]          # one card as it is kept on the board
Event = dict[str, Json]         # one event as it is kept on the board
Clause = dict[str, str]         # id, text and the commit that introduced it
Args = argparse.Namespace
Done = subprocess.CompletedProcess[str]
FunctionNode = Union[ast.FunctionDef, ast.AsyncFunctionDef]

def _pre_push() -> None:
    """Called by Git before a push, from the top of the repository. Each line on stdin is: local ref, local sha,
    remote ref, remote sha. The push is refused if any project here delivers through pull requests."""
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip()
    files = subprocess.run(["git", "ls-files", ".p8/config.json", "*/.p8/config.json"], cwd=top, capture_output=True, text=True).stdout.split()
    guarded = [f for f in files if json.load(open(os.path.join(top, f))).get("delivery", {}).get("pull_requests", True)]
    if not guarded:
        sys.exit(0)
    for line in sys.stdin:
        parts = line.split()
        if len(parts) == 4 and parts[2] == "refs/heads/main" and parts[3] != "0" * 40:
            sys.exit("p8: delivery.pull_requests is true, so main on origin moves only through a pull request.\n"
                     "    Use: p8 pr <name> --title \"ADR: ...\" --body <file>\n"
                     "    To push straight to main, a person sets: p8 set delivery.pull_requests false")
    sys.exit(0)

if len(sys.argv) > 1 and sys.argv[1] == "pre-push":
    _pre_push()

if len(sys.argv) > 1 and sys.argv[1] == "init":  # the one command that runs before a project exists
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import p8_init
    p8_init.main(sys.argv[2:])
    sys.exit(0)

def git_out(*a: str) -> str:
    """One git command run where the tool was started, before the project is known. The tool stops outside a repository."""
    r = subprocess.run(["git", *a], capture_output=True, text=True)
    if r.returncode:
        sys.exit("p8: not inside a git repository")
    return r.stdout.strip()

def project_root() -> str:
    """The project is the nearest folder above the current one that holds .p8/schematic.json."""
    d = os.getcwd()
    while True:
        if os.path.exists(os.path.join(d, ".p8", "schematic.json")):
            return d
        up = os.path.dirname(d)
        if up == d:
            sys.exit("p8: no .p8/schematic.json here or above. Run p8 from inside a project.")
        d = up

TOP = os.path.realpath(git_out("rev-parse", "--show-toplevel"))
ROOT = os.path.realpath(project_root())
PREFIX = "" if ROOT == TOP else os.path.relpath(ROOT, TOP).replace(os.sep, "/") + "/"
P8DIR = os.path.join(git_out("rev-parse", "--absolute-git-dir"), "p8")
os.makedirs(P8DIR, exist_ok=True)
ENTRY = os.path.abspath(__file__)  # the script a person runs: the hook and the clean-copy check call it again
ZERO = "0" * 40
BOARD = "refs/heads/p8-board"      # the board is a branch, so any clone and any device can read it
REMOTE = "refs/remotes/origin/p8-board"

def git(*a: str, inp: str | None = None, check: bool = True, env: dict[str, str] | None = None) -> Done:
    """One git command run in the project root. The tool stops if it fails, unless check is False."""
    r = subprocess.run(["git", *a], cwd=ROOT, input=inp, capture_output=True, text=True, env=env)
    if check and r.returncode:
        sys.exit("p8: git %s failed: %s" % (" ".join(a), r.stderr.strip()))
    return r

def schematic() -> Json:
    """The schematic of the project, read from .p8/schematic.json."""
    with open(os.path.join(ROOT, ".p8", "schematic.json")) as f:
        return json.load(f)

PKG: str = schematic()["package"]
PROJECT: str = schematic().get("name", os.path.basename(ROOT))
FORMER: list[str] = schematic().get("moved_from", [])

# ---- settings: the choices a team makes. Skills read them, the tool enforces them. ----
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

def local(path: str) -> str | None:
    """A path as Git reports it, made relative to the project. None if it lies outside the project."""
    if path.startswith(PREFIX):
        return path[len(PREFIX):]
    for old in FORMER:  # where the project lived earlier in this repository's history
        if path.startswith(old):
            return path[len(old):]
    return None

# ---- board: a branch of its own. One file per card, one commit per event. ----
# The subject of each commit is a plain sentence. The body is the event as JSON.
def tip(ref: str = BOARD) -> str | None:
    """The commit a ref points at, or None if there is no such ref."""
    r = git("rev-parse", "-q", "--verify", ref, check=False)
    return r.stdout.strip() if r.returncode == 0 else None

def commit_at(ref: str) -> str:
    """The commit a ref points at. The tool stops if there is none."""
    return git("rev-parse", "-q", "--verify", ref + "^{commit}").stdout.strip()

def is_ancestor(old: str, new: str) -> bool:
    """Whether one commit is in the history of another."""
    return git("merge-base", "--is-ancestor", old, new, check=False).returncode == 0

def card_path(cid: str) -> str:
    """Where a card is kept on the board branch."""
    return "%s/cards/%s.json" % (PROJECT, cid)

def blob_at(commit: str | None, path: str) -> str | None:
    """The blob a path holds at a commit, or None."""
    if not commit:
        return None
    r = git("rev-parse", "-q", "--verify", "%s:%s" % (commit, path), check=False)
    return r.stdout.strip() if r.returncode == 0 else None

def identity(who: str, mail: str | None = None, when: str | None = None) -> dict[str, str]:
    """The environment in which Git writes a commit as this author and committer, at this time if one is given."""
    mail = mail or who + "@p8.local"
    env = dict(os.environ, GIT_AUTHOR_NAME=who, GIT_AUTHOR_EMAIL=mail, GIT_COMMITTER_NAME=who, GIT_COMMITTER_EMAIL=mail)
    if when:
        env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = when + " +0000"
    return env

def identity_of(commit: str) -> dict[str, str]:
    """The identity and the time a commit was written with, so a copy of it reads the same."""
    who, mail, when = git("log", "-1", "--format=%an|%ae|%at", commit).stdout.strip().split("|")
    return identity(who, mail, when)

def new_tree(base: str | None, files: dict[str, str]) -> str:
    """The tree of base with these files changed, built in an index of its own."""
    fd, idx = tempfile.mkstemp(prefix="p8-index-"); os.close(fd); os.unlink(idx)
    env = dict(os.environ, GIT_INDEX_FILE=idx)
    try:
        git("read-tree", base if base else "--empty", env=env)
        for path, sha in files.items():
            git("update-index", "--add", "--cacheinfo", "100644,%s,%s" % (sha, path), env=env)
        return git("write-tree", env=env).stdout.strip()
    finally:
        if os.path.exists(idx):
            os.unlink(idx)

def new_commit(parent: str | None, files: dict[str, str], message: str, who: str = "p8", when: int | None = None) -> str:
    """Make a commit on top of parent with these files changed. Touches no working file and no shared index."""
    args = ["commit-tree", new_tree(parent, files), "-m", message] + (["-p", parent] if parent else [])
    return git(*args, env=identity(who, when=str(when) if when else None)).stdout.strip()

SAY: dict[str, str] = {
    "claim": "{agent} claimed {card}", "done": "{agent} closed {card}", "commit": "{agent} committed {commit} on {card}",
    "need": "{agent} asked for {path}", "occupied": "{agent} found {holder} already on {card}",
    "test": "{agent} ran the {module} tests", "check": "schematic check, {violations} problems",
    "unowned_dirty": "{agent} saw changes in no box", "open": "card {card} opened",
    "setting": "setting {key} is now {value}", "pr": "pull request {name}: {title}",
    "break_found": "the break was traced to commit {commit}",
    "follow": "the workspace followed main on origin to {onto}",
    "decision": "{agent} decided: {what}", "note": "{agent}: {text}", "steer": "{agent} to {to}: {text}",
    "progress": "{agent} is at step {step} of {of} on {card}: {note}", "parked": "card {card} moved to the roadmap",
    "extend": "{agent} asked to extend {card} into the module {module}, granted: {granted}",
    "rebox": "card {card} takes its box from its surface in the schematic", "verified": "{agent} verified the work locally in {secs}s", "retro": "retro held, {items} items reviewed"}

def record(kind: str, _files: dict[str, str] | None = None, _guard: Callable[[str | None], bool] | None = None, **fields: Json) -> bool:
    """Add one event to the board, with any card files it changes. guard(tip) may refuse. Returns False if refused."""
    rec = {"t": round(time.time(), 3), "kind": kind, "project": PROJECT, **fields}
    try:
        subject = SAY.get(kind, kind).format(**fields)
    except KeyError:
        subject = kind
    msg = "%s: %s\n\n%s" % (PROJECT, subject, json.dumps(rec, sort_keys=True))
    for _ in range(200):
        parent = tip()
        if _guard and not _guard(parent):
            return False
        new = new_commit(parent, _files or {}, msg, who=fields.get("agent") or "p8")
        if git("update-ref", BOARD, new, parent or ZERO, check=False).returncode == 0:
            return True
        time.sleep(0.01)
    sys.exit("p8: the board kept changing, gave up")

def event(kind: str, **fields: Json) -> None:
    """Add one message to the record that changes no card."""
    record(kind, **fields)

def events() -> list[Event]:
    """Every message on the record for this project, oldest first."""
    if not tip():
        return []
    out = []
    for body in git("log", "--reverse", "--format=%b%x00", BOARD).stdout.split("\x00"):
        body = body.strip()
        if body.startswith("{"):
            e = json.loads(body.splitlines()[0])
            if e.get("project") == PROJECT:
                out.append(e)
    return out

def read_card(cid: str) -> tuple[str | None, Card | None]:
    """A card as the board holds it now, with the blob it was read from."""
    sha = blob_at(tip(), card_path(cid))
    if not sha:
        return None, None
    return sha, json.loads(git("cat-file", "-p", sha).stdout)

def held_card(cid: str, agent: str) -> tuple[str | None, Card]:
    """The card, if this agent holds it. The tool stops if it does not."""
    sha, card = read_card(cid)
    if card is None or card.get("owner") != agent:
        sys.exit("p8: %s does not hold card %s" % (agent, cid))
    return sha, card

def write_card(cid: str, data: Card, old: str | None, kind: str, **fields: Json) -> bool:
    """Change a card only if it still is what the caller read. That is the claim."""
    sha = git("hash-object", "-w", "--stdin", inp=json.dumps(data, sort_keys=True, indent=1) + "\n").stdout.strip()
    return record(kind, _files={card_path(cid): sha}, _guard=lambda t: blob_at(t, card_path(cid)) == old, card=cid, **fields)

def all_cards() -> dict[str, Card]:
    """Every card of this project on the board, by id."""
    t = tip()
    if not t:
        return {}
    names = git("ls-tree", "--full-tree", "--name-only", t, "%s/cards/" % PROJECT, check=False).stdout.split()
    found = {os.path.basename(n)[:-5]: read_card(os.path.basename(n)[:-5])[1] for n in names}
    return {cid: c for cid, c in found.items() if c is not None}

# ---- sync: the same board on every device ----
def has_origin() -> bool:
    """Whether there is an origin to share with, and the tool is not told to stay offline."""
    return not os.environ.get("P8_OFFLINE") and git("remote", "get-url", "origin", check=False).returncode == 0

def unmoved_files(commit: str, onto: str) -> dict[str, str] | None:
    """The files one board event changes, or None if any of them is no longer what the event started from."""
    files: dict[str, str] = {}
    lost = False
    for line in git("diff-tree", "-r", "--no-commit-id", "--root", commit).stdout.splitlines():
        meta, path = line.split("\t")
        before, after = meta.split()[2], meta.split()[3]
        if (blob_at(onto, path) or ZERO) != before:
            lost = True
        files[path] = after
    return None if lost else files

def replay(mine: str, theirs: str, dropped: list[str]) -> str:
    """Both sides moved. Replay my events on theirs. An event loses if its card changed over there."""
    base = git("merge-base", mine, theirs, check=False).stdout.strip()
    new = theirs
    for c in git("rev-list", "--reverse", ("%s..%s" % (base, mine)) if base else mine).stdout.split():
        msg = git("log", "-1", "--format=%B", c).stdout
        who, when = git("log", "-1", "--format=%an|%at", c).stdout.strip().split("|")
        files = unmoved_files(c, new)
        if files is None:
            dropped.append(msg.splitlines()[0])
            continue
        new = new_commit(new, files, msg, who=who, when=int(when))
    return new

def take_in(mine: str | None, theirs: str, dropped: list[str]) -> bool:
    """Make the local board hold what origin has. False if the board moved meanwhile, so the caller starts again."""
    if not mine or is_ancestor(mine, theirs):
        return git("update-ref", BOARD, theirs, mine or ZERO, check=False).returncode == 0
    if is_ancestor(theirs, mine):
        return True
    return git("update-ref", BOARD, replay(mine, theirs, dropped), mine, check=False).returncode == 0

def push_board(mine: str) -> bool:
    """Push the board. False only when origin moved first, so the caller fetches again."""
    p = git("push", "-q", "origin", BOARD + ":" + BOARD, check=False)
    if p.returncode == 0:
        git("update-ref", REMOTE, mine)
        return True
    if "rejected" not in p.stderr and "fetch first" not in p.stderr:
        print("p8: could not push the board: " + (p.stderr.strip().splitlines() or ["unknown error"])[-1])
        return True
    return False

def sync() -> list[str]:
    """Bring in the board from origin, replay what only this device has on top of it, and push. Returns dropped events."""
    if not has_origin():
        return []
    dropped: list[str] = []
    for _ in range(5):
        f = git("fetch", "-q", "origin", "+refs/heads/p8-board:" + REMOTE, check=False)
        if f.returncode and "couldn't find remote ref" not in f.stderr:
            print("p8: could not reach origin, working on the local board")
            return dropped
        theirs, mine = tip(REMOTE) if f.returncode == 0 else None, tip()
        if theirs and mine != theirs and not take_in(mine, theirs, dropped):
            continue
        mine = tip()
        if not mine or mine == tip(REMOTE) or push_board(mine):
            return dropped
    print("p8: the board on origin kept moving, try p8 sync again")
    return dropped

# ---- jurisdiction: which module a file belongs to, read from the schematic and never from a pattern ----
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

# ---- clauses: read from commit messages, oldest first ----
def clauses() -> tuple[dict[str, Clause], dict[str, Clause]]:
    """The clauses in the commit messages of the trunk: the live ones and the superseded ones, by id."""
    log = git("log", "--reverse", "--format=%H%n%B%n==END==").stdout
    live: dict[str, Clause] = {}
    dead: dict[str, Clause] = {}
    for block in log.split("==END==\n"):
        lines = block.strip().split("\n")
        if not lines or not lines[0]:
            continue
        sha = lines[0][:8]
        for l in lines[1:]:
            if l.startswith("Clause: "):
                cid, _, text = l[8:].partition(": ")
                live[cid] = {"id": cid, "text": text, "commit": sha}
            elif l.startswith("Supersedes: "):
                old = l[12:].strip()
                if old in live:
                    dead[old] = live.pop(old)
    return live, dead

# ---- commands ----
def surface_of(drawn: Card, cur: Card) -> list[str]:
    """The modules a card works on: the ones the schematic gives it, then the ones it was extended into."""
    drawn_for: list[str] = drawn["surface"]
    return drawn_for + [m for m in cur.get("extended", []) if m not in drawn_for]

def cmd_init_board(a: Args) -> None:
    """Open a card on the board for each card in the schematic, and give each card the surface the schematic gives it."""
    s = schematic()
    for c in s["cards"]:
        sha, cur = read_card(c["id"])
        if cur is None:
            write_card(c["id"], {**c, "status": "open", "owner": None}, None, "open")
        elif "surface" in c and (cur.get("surface") != surface_of(c, cur) or "box" in cur):  # the schematic is the source
            cur = {k: v for k, v in cur.items() if k != "box"}
            cur["surface"] = surface_of(c, cur)
            write_card(c["id"], cur, sha, "rebox")
    sync()
    print("board ready: %d cards" % len(s["cards"]))

def cmd_board(a: Args) -> None:
    """The cards on the board with their holders, and the ones in nobody's hands."""
    sync()
    cards = {k: c for k, c in all_cards().items() if c["status"] != "parked"}
    for cid, c in sorted(cards.items()):
        print("%-18s %-6s %-10s %s" % (cid, c["status"], c.get("owner") or "-", c["title"]))
    idle = [cid for cid, c in cards.items() if c["status"] == "open"]
    if idle:
        print("idle: %s. A card on the board should be in someone's hands. Claim it, or park it on the roadmap with p8 park." % ", ".join(sorted(idle)))

def cmd_park(a: Args) -> None:
    """Take a card off the board. Work that nobody is doing now belongs on the roadmap, not on the board."""
    sha, c = read_card(a.card)
    if c is None:
        sys.exit("p8: no such card " + a.card)
    if c["status"] == "doing":
        sys.exit("p8: %s holds that card. It is in progress, so it stays on the board." % c.get("owner"))
    c["status"], c["owner"] = "parked", None
    write_card(a.card, c, sha, "parked", why=a.why)
    sync()
    print("parked %s. p8 roadmap lists it with the reason it waits." % a.card)

def cmd_roadmap(a: Args) -> None:
    """The cards that wait, each with the reason it waits. The roadmap is read from the board, so no document holds it."""
    sync()
    why = {e["card"]: e.get("why") for e in events() if e["kind"] == "parked"}  # the latest reason wins
    parked = {cid: c for cid, c in all_cards().items() if c["status"] == "parked"}
    for cid, c in sorted(parked.items()):
        print("%-18s %s" % (cid, c["title"]))
        print("    waits: %s" % (why.get(cid) or "no reason was recorded"))
    print("%d cards on the roadmap" % len(parked))

def occupied(a: Args, holder: str | None) -> None:
    """Record that a card was found in other hands, say so and end with status 3."""
    event("occupied", agent=a.agent, card=a.card, holder=holder)
    print("occupied by %s. Delegate to them or take other work." % holder)
    sys.exit(3)

def cmd_claim(a: Args) -> None:
    """Take a card. The first claim to reach the board holds it and any other is told who does."""
    sync()
    for _ in range(20):
        sha, c = read_card(a.card)
        if c is None:
            sys.exit("p8: no such card " + a.card)
        if c.get("owner") and c["owner"] != a.agent:
            occupied(a, c["owner"])
        c["owner"], c["status"] = a.agent, "doing"
        if write_card(a.card, c, sha, "claim", agent=a.agent):
            sync()  # if another device claimed it first, my claim is dropped here
            holder = (read_card(a.card)[1] or {}).get("owner")
            if holder != a.agent:
                occupied(a, holder)
            print("claimed %s. Your box:" % a.card)
            for pat in box_of(c):
                print("  " + pat)
            return
        time.sleep(0.05)
    sys.exit("p8: could not claim, the card kept changing")

def cmd_extend(a: Args) -> None:
    """Grow the surface of a card you hold by one module. It takes a module, never a path. It is granted at once
    when no other card in someone's hands has that module, and refused when one does. Either way it is recorded: an
    extension is a boundary that was drawn too small."""
    sha, card = held_card(a.card, a.agent)
    if "surface" not in card:
        sys.exit("p8: card %s has no surface. Its schematic still uses pattern boxes, and a box grows by module only." % a.card)
    if a.module not in [m["id"] for m in schematic()["modules"]]:
        sys.exit("p8: no module %s in the schematic. p8 extend takes a module, never a path. A file that belongs to no module is a hole "
                 "in the schematic: record it with p8 need .p8/schematic.json --agent %s --why \"...\"" % (a.module, a.agent))
    cards = all_cards()
    other = next((k for k, c in sorted(cards.items()) if k != a.card and c["status"] == "doing" and a.module in c.get("surface", [])), None)
    if other:
        holder = cards[other].get("owner")
        event("extend", agent=a.agent, card=a.card, module=a.module, why=a.why, granted=False, other=other, holder=holder)
        sync()
        print("occupied by %s: ask them on the bus or work elsewhere" % holder)
        sys.exit(3)
    if a.module not in card["surface"]:
        card["extended"] = card.get("extended", []) + [a.module]
        card["surface"] = card["surface"] + [a.module]
    if not write_card(a.card, card, sha, "extend", agent=a.agent, module=a.module, why=a.why, granted=True):
        sys.exit("p8: the card changed meanwhile, try again")
    sync()
    print("extended %s. Your box:" % a.card)
    for line in box_of(card):
        print("  " + line)

def cmd_who(a: Args) -> None:
    """Where a path falls: its module, and the card and holder if a card has that module in its surface."""
    cid, owner = owner_of(a.path, all_cards())
    held = "card %s, held by %s" % (cid, owner) if cid else "no card"
    if not declares_jurisdiction(schematic()):
        print("%s is in the box of card %s, held by %s" % (a.path, cid, owner) if cid else "%s is in no box. It belongs to the design stage." % a.path)
    elif module_of_path(a.path) is None:
        print("%s: a hole in the schematic. It belongs to no module, so nobody can commit it. Record it with p8 need .p8/schematic.json" % a.path)
    else:
        print("%s: module %s, %s" % (a.path, module_of_path(a.path), held))

def cmd_need(a: Args) -> None:
    """Record that the work needs something outside the box. The file is not edited."""
    cid, owner = owner_of(a.path, all_cards())
    event("need", agent=a.agent, path=a.path, why=a.why, card=cid, holder=owner)
    print("logged. %s belongs to %s. Do not edit it. Work around it or stop and report." % (a.path, owner or "the design stage"))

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

# ---- delta: what Git sees against what the board says ----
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

def cmd_delta(a: Args) -> None:
    """What Git sees against what the board says: every changed file with the module and the card it falls under,
    in groups. With --agent the groups are that agent's. It ends with status 0 only when no changed file sits in a
    module nobody holds or in no module, and no new file in the agent's surface is missing from the last commit."""
    groups = delta(a.agent)
    for g, title in GROUPS.items():
        print("%s: %d" % (title, len(groups[g])))
        for c in groups[g]:
            held = "card %s (%s)" % (c.card, c.holder) if c.card else "no card"
            print("  %s  module %s, %s" % (c.path, c.module or "-", held))
    sys.exit(1 if groups["free"] or groups["hole"] or groups["new"] else 0)

def cmd_commit(a: Args) -> None:
    """Commit the changed files inside the card's box, and nothing else."""
    sha, card = held_card(a.card, a.agent)
    t0 = time.time()
    lock = open(os.path.join(P8DIR, "commit.lock"), "w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    waited = round(time.time() - t0, 3)
    cards = all_cards()
    changed = changed_paths()
    mine = [p for p in changed if in_box(p, card)]
    unowned = [p for p in changed if owner_of(p, cards)[0] is None]
    if unowned:
        event("unowned_dirty", agent=a.agent, paths=unowned)
    if not mine:
        sys.exit("p8: nothing changed inside your box")
    msg = a.message.strip() + "\n\nCard: %s\nAgent: %s" % (a.card, a.agent)
    if a.clauses:
        msg += "\nClauses: " + a.clauses
    # A file whose removal is already staged is in neither the folder nor the index, so git add cannot name it.
    # git commit can: it takes each path as the working folder has it, present or gone.
    present = [p for p in mine if os.path.lexists(os.path.join(ROOT, p)) or not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    if present:
        git("add", "--", *present)
    git("commit", "-q", "-m", msg, "--", *mine, env=identity(a.agent))
    head = git("rev-parse", "--short", "HEAD").stdout.strip()
    event("commit", agent=a.agent, card=a.card, commit=head, files=len(mine), waited=waited)
    print("committed %s: %d files" % (head, len(mine)))

def run_tests(target: str) -> tuple[int, float, str]:
    """Run pytest on a target in the project: its status, the seconds it took and what it printed."""
    t0 = time.time()
    r = subprocess.run([sys.executable, "-m", "pytest", "-q", "-x", target], cwd=ROOT, capture_output=True, text=True)
    return r.returncode, round(time.time() - t0, 2), (r.stdout + r.stderr)

def cmd_test(a: Args) -> None:
    """Run the contract tests of one module and record the run."""
    rc, secs, out = run_tests("tests/" + a.module)
    event("test", agent=a.agent, module=a.module, rc=rc, secs=secs)
    print("\n".join(out.strip().splitlines()[-25:]))
    sys.exit(rc)

def cmd_done(a: Args) -> None:
    """Close a card. It closes only when its contract tests ran and passed, and a skipped test does not count."""
    sha, card = held_card(a.card, a.agent)
    target = "tests/" + card["module"]
    rc, secs, out = run_tests(target if os.path.isdir(os.path.join(ROOT, target)) else "tests")
    event("test", agent=a.agent, module=card["module"], rc=rc, secs=secs)
    if rc:
        print("\n".join(out.strip().splitlines()[-25:]))
        sys.exit("p8: contract tests fail, card stays open")
    summary = out.strip().splitlines()[-1] if out.strip() else ""
    if "skipped" in summary or "passed" not in summary:
        sys.exit("p8: contract tests did not all run (%s). A skipped test proves nothing, card stays open" % summary)
    card["status"] = "done"
    if not write_card(a.card, card, sha, "done", agent=a.agent):
        sys.exit("p8: the card changed while the tests ran, try again")
    sync()
    print("card %s done" % a.card)

# ---- check: the schematic, the cap on gating tests and the quality settings ----
def module_of(path: str) -> str | None:
    """The module of the package a source file belongs to by its folder, for the arrow rule."""
    parts = path.split("/")
    return parts[1] if len(parts) > 2 and parts[0] == PKG else None

def package_sources() -> list[str]:
    """Every Python file of the package, as a path from the project root."""
    return [os.path.relpath(os.path.join(dirpath, fn), ROOT)
            for dirpath, _, files in os.walk(os.path.join(ROOT, PKG)) for fn in sorted(files) if fn.endswith(".py")]

def parsed(rel: str) -> ast.Module:
    """The syntax tree of one source file of the project."""
    with open(os.path.join(ROOT, rel)) as f:
        return ast.parse(f.read())

def imported_names(tree: ast.Module) -> list[str]:
    """Every module name a file imports."""
    names: list[str] = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            names += [n.name for n in node.names]
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            names.append(node.module)
    return names

def import_problems(rel: str, me: str, name: str, arrows: set[tuple[str, str]], aspects: set[str]) -> list[str]:
    """What is wrong with one import in one file of module me: a fake, a missing arrow or a reach behind an interface."""
    bad = ["%s: imports a fake (%s)" % (rel, name)] if name.split(".")[0] == "fakes" else []
    if not name.startswith(PKG + "."):
        return bad
    target = name.split(".")[1]
    if target == me:
        return bad
    if target not in aspects and (me, target) not in arrows:
        bad.append("%s: imports %s but the schematic has no arrow %s -> %s" % (rel, name, me, target))
    elif name != "%s.%s.interface" % (PKG, target):
        bad.append("%s: reaches behind the interface of %s (%s)" % (rel, target, name))
    return bad

def arrow_problems(s: Json) -> list[str]:
    """Imports that the schematic does not allow, in every file that belongs to a module."""
    arrows = {(x, y) for x, y in s["arrows"]}
    aspects = {m["id"] for m in s["modules"] if m["layer"] == "aspect"}
    bad: list[str] = []
    for rel in package_sources():
        me = module_of(rel)
        if me is None:
            continue
        try:
            tree = parsed(rel)
        except SyntaxError as e:
            bad.append("%s: does not parse (%s)" % (rel, e.msg))
            continue
        for name in imported_names(tree):
            bad += import_problems(rel, me, name, arrows, aspects)
    return bad

def cap_problems(s: Json) -> list[str]:
    """Surfaces with more gating tests than testing.cap_per_surface allows."""
    cap = setting("testing.cap_per_surface")
    bad = []
    for m in s["modules"]:
        p = os.path.join(ROOT, "tests", m["id"], "test_contract.py")
        if os.path.exists(p):
            n = sum(isinstance(x, ast.FunctionDef) and x.name.startswith("test_") for x in ast.parse(open(p).read()).body)
            if n > cap:
                bad.append("tests/%s: %d gating tests, the cap is %d. Remove or merge one." % (m["id"], n, cap))
    return bad

def tracked() -> list[str]:
    """Every file of the project that Git tracks, as a path from the project root."""
    found = [local(f) for f in git("ls-files", "--full-name").stdout.splitlines()]
    return [f for f in found if f is not None]

def written_by_hand(s: Json) -> list[str]:
    """Every pattern or hand-written box in the schematic. Jurisdiction is full paths, folders and module ids only."""
    bad = [".p8/schematic.json: module %s owns by a pattern (%s)" % (m["id"], w)
           for m in s["modules"] for w in m.get("files", []) + m.get("homes", []) if any(ch in w for ch in "*?[")]
    return bad + [".p8/schematic.json: card %s has a box written by hand" % c["id"] for c in s["cards"] if "box" in c]

def jurisdiction_problems(s: Json) -> list[str]:
    """Tracked files that belong to no module or to more than one, and anything in the schematic written as a pattern."""
    if not declares_jurisdiction(s):
        print("finding: this schematic still uses pattern boxes, so no file is checked against a module")
        return []
    bad = []
    for f in tracked():
        found = owners(f, s["modules"])
        if not found:
            bad.append("%s: in no module" % f)
        elif len(found) > 1:
            bad.append("%s: in more than one module (%s)" % (f, " and ".join(found)))
    return bad + written_by_hand(s)

def cmd_check(a: Args) -> None:
    """Judge the project against its schematic and settings: jurisdiction, arrows, the cap on gating tests and code quality."""
    s = schematic()
    bad = jurisdiction_problems(s) + arrow_problems(s) + cap_problems(s) + quality_problems()
    if not os.environ.get("P8_NO_RECORD"):  # a build or a bisect step checks many times and must not fill the board
        event("check", violations=len(bad))
    print("\n".join(bad) if bad else "schematic and imports agree")
    sys.exit(1 if bad else 0)

BRANCHES = (ast.If, ast.For, ast.While, ast.Try, ast.With, ast.BoolOp, ast.IfExp, ast.ExceptHandler, ast.comprehension)

def untyped(where: str, f: FunctionNode) -> list[str]:
    """The parameters and the return of one function that have no type."""
    args = f.args.posonlyargs + f.args.args + f.args.kwonlyargs + [x for x in (f.args.vararg, f.args.kwarg) if x]
    missing = [x.arg for x in args if x.annotation is None and x.arg not in ("self", "cls")]
    bad = ["%s: no type on %s" % (where, ", ".join(missing))] if missing else []
    return bad + (["%s: no return type" % where] if f.returns is None else [])

def function_problems(where: str, f: FunctionNode, q: dict[str, Json]) -> list[str]:
    """What one function breaks of the quality settings: its types, its length and its branches."""
    bad = untyped(where, f) if q.get("typed") else []
    lines = (f.end_lineno or f.lineno) - f.lineno + 1
    if q.get("max_function_lines") and lines > q["max_function_lines"]:
        bad.append("%s: %d lines, the limit is %d" % (where, lines, q["max_function_lines"]))
    branches = sum(isinstance(n, BRANCHES) for n in ast.walk(f))
    if q.get("max_branches") and branches > q["max_branches"]:
        bad.append("%s: %d branches, the limit is %d" % (where, branches, q["max_branches"]))
    return bad

def quality_problems() -> list[str]:
    """Typing and size rules from the quality settings, checked on every function in the package. No model involved."""
    q = {k.split(".")[1]: setting(k) for k in PARAMS if k.startswith("quality.")}
    bad: list[str] = []
    for rel in package_sources():
        try:
            tree = parsed(rel)
        except SyntaxError:  # the arrow check reports a file that does not parse
            continue
        for f in ast.walk(tree):
            if isinstance(f, (ast.FunctionDef, ast.AsyncFunctionDef)):
                bad += function_problems("%s:%d %s" % (rel, f.lineno, f.name), f, q)
    return bad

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

def cmd_audit(a: Args) -> None:
    """Every file an agent committed outside the box of the card its commit names."""
    total, leaks = box_leaks()
    for sha, author, path in leaks:
        print("LEAK %s %s touched %s" % (sha, author, path))
    print("%d files committed by agents, %d outside their box" % (total, len(leaks)))

def cmd_events(a: Args) -> None:
    """The record counted by kind, with the requests, collisions and commit waits."""
    ev = events()
    counts: dict[str, int] = {}
    for e in ev:
        counts[e["kind"]] = counts.get(e["kind"], 0) + 1
    print(json.dumps(counts, sort_keys=True))
    for e in ev:
        if e["kind"] in ("need", "occupied", "unowned_dirty"):
            print(json.dumps(e))
    waits = [e["waited"] for e in ev if e["kind"] == "commit"]
    if waits:
        print("commit lock waits: max %.3fs, total %.3fs over %d commits" % (max(waits), sum(waits), len(waits)))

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

HOOK = """#!/bin/sh
# Installed by p8 guard. Refuses a push to main while delivery.pull_requests is true.
exec python3 "%s" pre-push "$@"
"""

def cmd_guard(a: Args) -> None:
    """Install the hook that refuses a push to main while pull requests are required."""
    hooks = os.path.join(git_out("rev-parse", "--absolute-git-dir"), "hooks")
    os.makedirs(hooks, exist_ok=True)
    path = os.path.join(hooks, "pre-push")
    with open(path, "w") as f:
        f.write(HOOK % ENTRY)
    os.chmod(path, 0o755)
    print("guard installed: a push to main is refused while delivery.pull_requests is true")

# ---- pull requests: the description is an ADR, and the decision is carried in Git ----
ADR_SECTIONS = ["## Context", "## Decision", "## Consequences", "## Alternatives rejected"]

def adr_gaps(body: str) -> list[str]:
    """The ADR sections a description lacks, then the ones it has with no text under them."""
    missing = [h for h in ADR_SECTIONS if h not in body]
    empty = [h for h in ADR_SECTIONS if h in body and not body.split(h, 1)[1].split("\n## ", 1)[0].strip()]
    return missing + empty

def with_decision(msg: str, block: str) -> str:
    """A commit message with the decision block added, before its trailers if it ends in trailers."""
    paras = msg.split("\n\n")
    trailers = len(paras) > 1 and all(re.match(r"^[A-Za-z-]+: ", l) for l in paras[-1].splitlines())
    paras = paras[:-1] + [block, paras[-1]] if trailers else paras + [block]
    return "\n\n".join(paras) + "\n"

def carry_decision(title: str, body: str) -> None:
    """The decision goes into Git inside the message of the last commit of the pull request, as a block that starts
    "Decision:". A commit of its own with no file changed was tried first and the host dropped it on a rebase merge."""
    head = commit_at("HEAD")
    msg = git("log", "-1", "--format=%B", head).stdout.rstrip("\n")
    if "\nDecision: " in msg:
        return
    if git("branch", "-r", "--contains", head).stdout.strip():
        sys.exit("p8: the last commit is already on origin, so its message cannot carry the decision. Commit the work this decision delivers first.")
    parents = [x for p in git("log", "-1", "--format=%P", head).stdout.split() for x in ("-p", p)]
    message = with_decision(msg, "Decision: %s\n\n%s" % (title, body.strip()))
    new = git("commit-tree", tree_of(head), *parents, "-m", message, env=identity_of(head)).stdout.strip()
    git("update-ref", "-m", "p8 pr decision", "HEAD", new, head)

def deliver_branch(branch: str) -> None:
    """Push the work to origin as a branch, or make the branch locally when there is no origin."""
    if has_origin():
        git("push", "-q", "origin", "HEAD:refs/heads/" + branch)
        url = git("remote", "get-url", "origin").stdout.strip()
        url = url[:-4] if url.endswith(".git") else url
        print("pushed %s" % branch)
        print("open: %s/compare/main...%s?expand=1" % (url, branch))
    else:
        git("update-ref", "refs/heads/" + branch, "HEAD")
        print("no origin, so the branch %s was made locally" % branch)

def cmd_pr(a: Args) -> None:
    """Push the work as a branch. The description of the pull request is written in ADR language and is checked here.
    It is not kept as a file in the repository: the pull request is where a decision is recorded."""
    if not a.title.startswith("ADR: "):
        sys.exit("p8: a pull request title starts with 'ADR: ' and states the decision")
    with open(a.body) as f:
        body = f.read()
    gaps = adr_gaps(body)
    if gaps:
        sys.exit("p8: the description needs text under each of: %s. Missing or empty: %s" % (", ".join(ADR_SECTIONS), ", ".join(gaps)))
    if not any(e["kind"] == "verified" and e.get("tree") == tree_of("HEAD") for e in events()):
        sys.exit("p8: this exact work has not been verified. Run p8 verify first. The trunk build is not there to catch what you could have caught.")
    branch = "pr/" + a.name
    carry_decision(a.title[5:], body)
    deliver_branch(branch)
    event("pr", name=a.name, title=a.title, branch=branch)
    sync()

def cmd_find_break(a: Args) -> None:
    """The local, Python-only tracer: which commit broke the tests. Git bisect does the search in a spare worktree,
    so the shared directory is untouched. The central build does not use this. It traces a break with p8b trunk."""
    good = a.good or git("rev-list", "--max-parents=0", "HEAD").stdout.split()[0]
    work = tempfile.mkdtemp(prefix="p8-bisect-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, "HEAD")
    run: Callable[..., Done] = lambda *c: subprocess.run(["git", *c], cwd=work, capture_output=True, text=True)
    # A skipped test proves nothing, so a run with skips counts as broken here, as it does when a card closes.
    test = ("cd %s && out=$(%s -B -m pytest -q -x -p no:cacheprovider %s 2>&1); rc=$?; "
            "echo \"$out\" | tail -1 | grep -q skipped && exit 1; exit $rc") % (PREFIX or ".", sys.executable, a.tests)
    try:
        if subprocess.run(["sh", "-c", test], cwd=work, capture_output=True).returncode == 0:
            print("the tests pass at HEAD, nothing to find")
            return
        run("bisect", "start", "HEAD", good)
        out = run("bisect", "run", "sh", "-c", test).stdout
        first = [l for l in out.splitlines() if "is the first bad commit" in l]
        if not first:
            sys.exit("p8: bisect found no single commit. Is %s really good?" % good[:8])
        sha = first[0].split()[0]
        body = git("log", "-1", "--format=%h %s%n%b", sha).stdout
        who = [l for l in body.splitlines() if l.startswith(("Card: ", "Agent: "))]
        print("first bad commit: " + body.splitlines()[0])
        print("\n".join(who) if who else "made by the design stage, outside any card")
        event("break_found", commit=sha[:8], card=next((l[6:] for l in who if l.startswith("Card: ")), None))
    finally:
        run("bisect", "reset")
        git("worktree", "remove", "--force", work, check=False)

def tree_of(commit: str) -> str:
    """The tree of a commit."""
    return git("rev-parse", commit + "^{tree}").stdout.strip()

# ---- follow: the workspace keeps up with main on origin ----
def undelivered(mine: str, theirs: str) -> list[str]:
    """The local commits that main on origin does not hold yet, newest first. The tool stops if origin holds work
    this workspace never delivered."""
    base = git("merge-base", mine, theirs, check=False).stdout.strip()
    local = git("rev-list", "--first-parent", ("%s..%s" % (base, mine)) if base else mine).stdout.split()
    want = tree_of(theirs)
    delivered = next((c for c in local if tree_of(c) == want), None)
    if delivered is None and tree_of(base or mine) != want and local:
        sys.exit("p8: main on origin holds work this workspace never delivered. Following that needs a real merge, which v0 does not do in a shared directory.")
    return local[:local.index(delivered)] if delivered else local

def replayed_on(onto: str, later: list[str]) -> str:
    """The same trees on a new parent, so files and index stay as they are."""
    new = onto
    for c in reversed(later):
        new = git("commit-tree", tree_of(c), "-p", new, "-m", git("log", "-1", "--format=%B", c).stdout, env=identity_of(c)).stdout.strip()
    return new

def unlanded(ref: str) -> list[str]:
    """The commits of a branch that change a file and whose change main on origin does not hold. A rebase lands a
    commit as a new one, so a change is matched by what it does to the files, never by its hash."""
    extra = [l[2:] for l in git("cherry", "refs/remotes/origin/main", ref).stdout.splitlines() if l.startswith("+")]
    return [c for c in extra if git("diff-tree", "-r", "--root", "--no-commit-id", "--name-only", c).stdout.strip()]

def landed_branches() -> list[str]:
    """The pr/* branches on origin that main on origin now holds in full."""
    git("fetch", "-q", "--prune", "origin", "+refs/heads/pr/*:refs/remotes/origin/pr/*", check=False)
    refs = git("for-each-ref", "--format=%(refname)", "refs/remotes/origin/pr/").stdout.split()
    return [r[len("refs/remotes/origin/"):] for r in refs if not unlanded(r)]

def say_landed() -> None:
    """Name the pull request branches that main on origin holds in full."""
    landed = landed_branches()
    if landed:
        print("fully in main on origin: %s. p8 does not delete a branch on origin. A person may." % ", ".join(landed))

def cmd_follow(a: Args) -> None:
    """Bring the workspace's main in step with main on origin after a pull request has landed.
    No working file is touched. Local commits that origin does not have yet are replayed on top.
    It ends by naming the pr/* branches on origin that main now holds in full."""
    if not has_origin():
        sys.exit("p8: no origin to follow")
    git("fetch", "-q", "origin", "+refs/heads/main:refs/remotes/origin/main")
    mine, theirs = commit_at("HEAD"), commit_at("refs/remotes/origin/main")
    if mine == theirs or is_ancestor(theirs, mine):
        print("main already holds everything on origin")
    else:
        follow_main(mine, theirs)
    say_landed()

def follow_main(mine: str, theirs: str) -> None:
    """Put the local commits origin does not have on top of main on origin, without touching a file."""
    later = undelivered(mine, theirs)
    new = replayed_on(theirs, later)
    if tree_of(new) != tree_of(mine):
        sys.exit("p8: following would change files in the shared directory, so nothing was moved")
    git("update-ref", "-m", "p8 follow", "HEAD", new, mine)
    event("follow", onto=theirs[:8], replayed=len(later))
    print("main now sits on origin (%s) with %d local commits replayed on top" % (theirs[:8], len(later)))

def cmd_verify(a: Args) -> None:
    """What a contributor owes before delivering: the schematic check and the project's tests, on their own machine,
    inside the time budget. It tests the committed work in a spare checkout, never the working directory, so what is
    verified is exactly what will be delivered. Nothing here runs on a pull request or a branch."""
    budget = setting("testing.local_budget_secs")
    head = commit_at("HEAD")
    work = tempfile.mkdtemp(prefix="p8-verify-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, head)
    where = os.path.join(work, PREFIX) if PREFIX else work
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
    try:
        chk = subprocess.run([sys.executable, ENTRY, "check"], cwd=where, capture_output=True, text=True, env=env)
        if chk.returncode:
            print(chk.stdout.strip() or chk.stderr.strip())
            sys.exit("p8: the schematic check fails on the committed work, so this is not verified")
        t0 = time.time()
        r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "-p", "no:cacheprovider", "tests"], cwd=where, capture_output=True, text=True, env=env)
        secs = round(time.time() - t0, 2)
    finally:
        git("worktree", "remove", "--force", work, check=False)
    summary = (r.stdout.strip().splitlines() or [""])[-1]
    if r.returncode:
        print("\n".join(r.stdout.strip().splitlines()[-15:]))
        sys.exit("p8: tests fail on the committed work, so this is not verified")
    if secs > budget:
        sys.exit("p8: the tests took %.0fs and the budget is %ds. Make them faster or fewer before you deliver." % (secs, budget))
    left = [p for p in changed_paths() if not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    event("verified", agent=a.agent, tree=tree_of(head), secs=secs, summary=summary)
    print("verified in %.2fs (budget %ds): %s" % (secs, budget, summary))
    if left:
        print("note: %d changed files are not committed and were not part of this. They will not be delivered." % len(left))

def cmd_decide(a: Args) -> None:
    """An agent records a choice it made on its own, so the supervisor can review it at the retro."""
    event("decision", agent=a.agent, what=a.what, why=a.why)
    sync()
    print("recorded. Carry on.")

# ---- Heliograph, the signal channel: flashes that are not kept ----
# The record channel is the branch p8-board: one commit per message, kept for good. The signal channel is the branch
# p8-now: always exactly one commit with no parent, holding one small file per agent, overwritten and force-pushed.
# It never grows and it starts no build. A page can poll it for live progress.
NOW = "refs/heads/p8-now"
NOW_REMOTE = "refs/remotes/origin/p8-now"

def flashes_at(commit: str | None) -> dict[str, tuple[str, Json]]:
    """Every flash a commit of the signal channel holds: its path, with its blob and what it says."""
    if not commit:
        return {}
    out: dict[str, tuple[str, Json]] = {}
    for line in git("ls-tree", "-r", commit).stdout.splitlines():
        meta, path = line.split("\t")
        sha = meta.split()[2]
        out[path] = (sha, json.loads(git("cat-file", "-p", sha).stdout))
    return out

def latest_flashes(*commits: str | None) -> dict[str, str]:
    """The newest flash of each agent across these commits, as path and blob. A flash seen only here and a flash
    seen only on origin are both kept."""
    best: dict[str, tuple[float, str]] = {}
    for commit in commits:
        for path, (sha, flash) in flashes_at(commit).items():
            if path not in best or flash.get("t", 0) > best[path][0]:
                best[path] = (flash.get("t", 0), sha)
    return {path: sha for path, (_, sha) in best.items()}

def signals() -> dict[str, Json]:
    """The latest flash from each agent of this project."""
    mine = {p: flash for p, (_, flash) in flashes_at(tip(NOW)).items() if p.startswith(PROJECT + "/")}
    return {os.path.basename(p)[:-5]: flash for p, flash in mine.items()}

def signal(agent: str, **fields: Json) -> None:
    """Overwrite this agent's flash. The channel is rewritten as a single commit and pushed over what was there."""
    if has_origin():
        git("fetch", "-q", "origin", "+refs/heads/p8-now:" + NOW_REMOTE, check=False)
    blob = git("hash-object", "-w", "--stdin", inp=json.dumps({"t": round(time.time(), 1), "agent": agent, **fields}, sort_keys=True) + "\n").stdout.strip()
    for _ in range(50):
        old = tip(NOW)
        files = {**latest_flashes(tip(NOW_REMOTE), old), "%s/%s.json" % (PROJECT, agent): blob}
        new = git("commit-tree", new_tree(None, files), "-m", "heliograph: the latest flash from each agent", env=identity("p8")).stdout.strip()
        if git("update-ref", NOW, new, old or ZERO, check=False).returncode == 0:
            if has_origin():
                git("push", "-q", "--force", "origin", NOW + ":" + NOW, check=False)
            return
        time.sleep(0.02)

def cmd_say(a: Args) -> None:
    """Publish one message on Heliograph, the message bus, on its record channel. Any kind, any fields. It is one commit on the bus branch."""
    fields = dict(f.split("=", 1) for f in a.fields)
    if a.to:
        fields["to"] = a.to
    if a.card:
        fields["card"] = a.card
    event(a.kind, agent=a.agent, text=a.text, **fields)
    sync()
    print("said")

def cmd_hear(a: Args) -> None:
    """Read Heliograph's record channel: every message for this project, oldest first, narrowed by kind, by who it is for, or to the last few."""
    ev = events()
    if a.kind:
        ev = [e for e in ev if e["kind"] in a.kind.split(",")]
    if a.to:
        ev = [e for e in ev if e.get("to") in (a.to, "all")]
    for e in ev[-a.last:]:
        rest = {k: v for k, v in e.items() if k not in ("t", "kind", "project", "agent", "text")}
        stamp = time.strftime("%H:%M:%S", time.gmtime(e["t"]))
        print("%s %-9s %-9s %s %s" % (stamp, e["kind"], e.get("agent") or "-", e.get("text") or "", json.dumps(rest, sort_keys=True) if rest else ""))

def cmd_progress(a: Args) -> None:
    """An agent says how far along a card is: which step of how many, and a few words. The board shows it as a bar."""
    held_card(a.card, a.agent)
    signal(a.agent, card=a.card, step=a.step, of=a.of, note=a.note)
    print("flashed: %d of %d" % (a.step, a.of))

def cmd_retro(a: Args) -> None:
    """What to bring to the meeting between the supervisor and the agents: everything since the last retro."""
    ev = events()
    last = max([i for i, e in enumerate(ev) if e["kind"] == "retro"], default=-1)
    since = ev[last + 1:]
    groups: list[tuple[str, str, Callable[[Event], str]]] = [
        ("Decisions agents made", "decision", lambda e: "%s: %s. Why: %s" % (e["agent"], e["what"], e["why"])),
        ("Requests outside a box", "need", lambda e: "%s wanted %s. Why: %s" % (e["agent"], e["path"], e["why"])),
        ("Cards found occupied", "occupied", lambda e: "%s found %s on %s" % (e["agent"], e.get("holder"), e["card"])),
        ("Boxes drawn too small", "extend", lambda e: "%s asked for the module %s on %s, %s. Why: %s" % (
            e["agent"], e["module"], e["card"], "granted" if e["granted"] else "refused, %s holds it" % e.get("holder"), e["why"])),
        ("Breaks traced", "break_found", lambda e: "commit %s, card %s" % (e["commit"], e.get("card"))),
        ("Settings changed", "setting", lambda e: "%s = %s" % (e["key"], json.dumps(e["value"])))]
    for title, kind, line in groups:
        rows = [line(e) for e in since if e["kind"] == kind]
        print("%s: %d" % (title, len(rows)))
        for r in rows:
            print("  - " + r)
    if a.close:
        event("retro", items=sum(e["kind"] in [g[1] for g in groups] for e in since))
        sync()
        print("retro closed. The next one starts from here.")

def cmd_sync(a: Args) -> None:
    """Bring the board in step with origin and say which messages were dropped."""
    dropped = sync()
    for d in dropped:
        print("dropped, the card had changed on origin: " + d)
    print("board is in step with origin" if has_origin() else "no origin, the board is local only")

# ---- export: the board as data, for an interface to draw ----
def box_overlaps(cards: dict[str, Card]) -> dict[str, list[dict[str, Json]]]:
    """For each card still in play, the other such cards whose boxes take in some of the same files. Each one is a
    collision known in advance. Cards with a surface collide on a module. A pattern box also holds files that do not
    exist yet, so every pattern is tried as a sample path."""
    play = {k: c for k, c in cards.items() if c["status"] != "done"}
    files = tracked() + [p.replace("*", "new") for c in play.values() for p in c.get("box", [])]
    held = {k: ({"module " + m for m in c["surface"]} if "surface" in c else {f for f in files if in_box(f, c)}) for k, c in play.items()}
    return {k: [{"card": o, "owner": play[o].get("owner"), "files": len(held[k] & held[o]), "example": sorted(held[k] & held[o])[0]}
                for o in sorted(play) if o != k and held[k] & held[o]] for k in play}

@dataclass(frozen=True)
class BoardData:
    """What every card view is drawn from: read once for the whole export."""
    schematic: Json
    events: list[Event]
    live_clauses: dict[str, Clause]
    subjects: dict[str, str]
    overlaps: dict[str, list[dict[str, Json]]]
    flashes: dict[str, Json]
    t0: float | None

    def rel(self, t: float) -> float | None:
        """A time as seconds since the first claim on the board."""
        return round(t - self.t0, 1) if self.t0 is not None else None

def test_runs(module: str, ev: list[Event]) -> dict[str, Json]:
    """How often the tests of a module ran, and how the last run went."""
    tests = [e for e in ev if e["kind"] == "test" and e["module"] == module]
    last = tests[-1] if tests else None
    return {"runs": len(tests), "last_secs": last["secs"] if last else None, "last_passed": (last["rc"] == 0) if last else None}

def typical_minutes(ev: list[Event]) -> float | None:
    """How long a card usually takes here, from the cards already closed: the middle value of claim to done.
    Cards closed within a minute were filled in after the fact and are left out."""
    start: dict[str, float] = {}
    took: list[float] = []
    for e in ev:
        if e["kind"] == "claim":
            start[e["card"]] = e["t"]
        elif e["kind"] == "done" and e.get("card") in start and e["t"] - start[e["card"]] > 60:
            took.append((e["t"] - start[e["card"]]) / 60)
    took.sort()
    return round(took[len(took) // 2], 1) if took else None

def card_progress(cid: str, mine: list[Event], d: BoardData) -> dict[str, Json] | None:
    """Where the holder says the card is: the flash on the signal channel, or failing that the last progress on the record."""
    last = next((f for f in d.flashes.values() if f.get("card") == cid), None) or next((e for e in reversed(mine) if e["kind"] == "progress"), None)
    return {"step": last["step"], "of": last["of"], "note": last.get("note", "")} if last else None

def card_minutes(status: str, mine: list[Event]) -> dict[str, Json]:
    """How long the card has been in hand, how long it took, and how long ago anything happened on it."""
    when: Callable[[str], float | None] = lambda kind: next((e["t"] for e in reversed(mine) if e["kind"] == kind), None)
    claim, done, now = when("claim"), when("done"), time.time()
    return {"minutes_in_hand": round((now - claim) / 60, 1) if status == "doing" and claim else None,
            "minutes_taken": round((done - claim) / 60, 1) if done and claim else None,
            "last_activity_minutes_ago": round((now - mine[-1]["t"]) / 60, 1) if mine else None}

def card_view(cid: str, c: Card, d: BoardData) -> dict[str, Json]:
    """One card as an interface needs it: who, what, where it sits in the schematic and what it touches."""
    mine = [e for e in d.events if e.get("card") == cid]
    first: Callable[[str], float | None] = lambda kind: next((d.rel(e["t"]) for e in mine if e["kind"] == kind), None)
    module: Json = next((m for m in d.schematic["modules"] if m["id"] == c["module"]), {})
    return {
        "id": cid, "title": c["title"], "module": c["module"], "status": c["status"], "owner": c.get("owner"),
        "progress": card_progress(cid, mine, d), **card_minutes(c["status"], mine),
        "box": box_of(c), "surface": c.get("surface"), "claimed_at": first("claim"), "done_at": first("done"), "layer": module.get("layer"),
        "uses": sorted(y for x, y in d.schematic["arrows"] if x == c["module"]),
        "used_by": sorted(x for x, y in d.schematic["arrows"] if y == c["module"]), "overlaps": d.overlaps.get(cid, []),
        "commits": [{"sha": e["commit"], "subject": d.subjects.get(e["commit"], ""), "files": e["files"]} for e in mine if e["kind"] == "commit"],
        "clauses": sorted(k for k in d.live_clauses if k.startswith(module.get("prefix", "?") + "-")),
        "tests": test_runs(c["module"], d.events),
    }

def agents_view(cards: dict[str, Card]) -> list[dict[str, Json]]:
    """Each agent that holds a card, with the cards it is working on now."""
    holders: dict[str, list[Card]] = {}
    for c in cards.values():
        if c.get("owner"):
            holders.setdefault(c["owner"], []).append(c)
    return [{"name": n, "cards": [c["id"] for c in cs if c["status"] == "doing"], "working": any(c["status"] == "doing" for c in cs)}
            for n, cs in sorted(holders.items())]

def measures(d: BoardData) -> dict[str, Json]:
    """The numbers the process is judged by, counted from the record."""
    count: Callable[[str], int] = lambda kind: sum(e["kind"] == kind for e in d.events)
    waits = [e["waited"] for e in d.events if e["kind"] == "commit"]
    return {"leaks": len(box_leaks()[1]), "requests_outside_box": count("need"),
            "occupied": count("occupied"), "max_commit_wait_secs": max(waits) if waits else 0,
            "live_clauses": len(d.live_clauses), "decisions": count("decision"), "surface_extensions": count("extend"),
            "known_overlaps": sum(len(v) for v in d.overlaps.values()) // 2}

WORDS: dict[str, str] = {"claim": "claimed", "commit": "committed", "done": "closed", "need": "asked for something outside the box on",
                         "occupied": "found someone already on", "decision": "decided something on their own"}

def cmd_export_board(a: Args) -> None:
    """Everything an interface needs to draw the board, as JSON on stdout."""
    sync()
    ev = events()
    cards = {k: c for k, c in all_cards().items() if c["status"] != "parked"}
    subjects = dict(l.split("|", 1) for l in git("log", "--format=%h|%s").stdout.splitlines())
    claims = [e["t"] for e in ev if e["kind"] == "claim"]
    d = BoardData(schematic(), ev, clauses()[0], subjects, box_overlaps(cards), signals(), min(claims) if claims else None)
    print(json.dumps({
        "project": PROJECT, "generated": time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()),
        "columns": [{"status": "open", "name": "Open"}, {"status": "doing", "name": "In progress"}, {"status": "done", "name": "Done"}],
        "cards": [card_view(cid, c, d) for cid, c in sorted(cards.items())],
        "agents": agents_view(cards),
        "measures": measures(d),
        "typical_card_minutes": typical_minutes(ev),
        "activity": [{"at": d.rel(e["t"]), "agent": e["agent"], "what": WORDS[e["kind"]], "card": e.get("card")}
                     for e in ev if e["kind"] in WORDS],
    }, indent=1))

def cmd_clauses(a: Args) -> None:
    """Every live clause with its text, and how many were superseded."""
    live, dead = clauses()
    for c in sorted(live.values(), key=lambda c: c["id"]):
        print("%-7s %s" % (c["id"], c["text"]))
    print("%d live, %d superseded" % (len(live), len(dead)))

Option = tuple[str, dict[str, Json]]  # one argument of a command, as argparse takes it
Command = tuple[str, Callable[[Args], None], list[Option]]
A: Option = ("--agent", {"required": True})

def board_commands() -> list[Command]:
    """The board: cards, boxes and what agents do on them."""
    return [
        ("init-board", cmd_init_board, []),
        ("board", cmd_board, []),
        ("park", cmd_park, [("card", {}), ("--why", {"required": True})]),
        ("roadmap", cmd_roadmap, []),
        ("claim", cmd_claim, [("card", {}), A]),
        ("extend", cmd_extend, [("card", {}), ("module", {}), A, ("--why", {"required": True})]),
        ("who", cmd_who, [("path", {})]),
        ("delta", cmd_delta, [("--agent", {"default": None})]),
        ("need", cmd_need, [("path", {}), A, ("--why", {"required": True})]),
        ("commit", cmd_commit, [("card", {}), A, ("-m", {"dest": "message", "required": True}), ("--clauses", {"default": ""})]),
        ("test", cmd_test, [("module", {}), A]),
        ("done", cmd_done, [("card", {}), A]),
        ("decide", cmd_decide, [A, ("--what", {"required": True}), ("--why", {"required": True})]),
        ("retro", cmd_retro, [("--close", {"action": "store_true"})]),
        ("sync", cmd_sync, []),
        ("export-board", cmd_export_board, []),
        ("events", cmd_events, []),
        ("audit", cmd_audit, []),
    ]

def bus_commands() -> list[Command]:
    """Heliograph: the record channel and the signal channel."""
    return [
        ("say", cmd_say, [("kind", {}), A, ("--text", {"default": ""}), ("--to", {"default": None}), ("--card", {"default": None}), ("fields", {"nargs": "*"})]),
        ("hear", cmd_hear, [("--kind", {"default": None}), ("--to", {"default": None}), ("--last", {"type": int, "default": 20})]),
        ("progress", cmd_progress, [("card", {}), A, ("--step", {"type": int, "required": True}), ("--of", {"type": int, "required": True}), ("--note", {"default": ""})]),
    ]

def trunk_commands() -> list[Command]:
    """The trunk: checks, clauses, settings and delivery."""
    return [
        ("check", cmd_check, []),
        ("clauses", cmd_clauses, []),
        ("find-break", cmd_find_break, [("--good", {"default": None}), ("--tests", {"default": "tests"})]),
        ("follow", cmd_follow, []),
        ("verify", cmd_verify, [("--agent", {"default": "p8"})]),
        ("settings", cmd_settings, []),
        ("set", cmd_set, [("key", {}), ("value", {})]),
        ("guard", cmd_guard, []),
        ("pr", cmd_pr, [("name", {}), ("--title", {"required": True}), ("--body", {"required": True})]),
    ]

def main() -> None:
    """Read the command line and run the command it names."""
    p = argparse.ArgumentParser(prog="p8")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name, fn, options in board_commands() + bus_commands() + trunk_commands():
        doc = " ".join((fn.__doc__ or "").split())  # a command explains itself once, in its docstring
        sp = sub.add_parser(name, help=doc.split(". ")[0], description=doc)
        for arg, kw in options:
            sp.add_argument(arg, **kw)
        sp.set_defaults(fn=fn)
    a = p.parse_args()
    a.fn(a)

if __name__ == "__main__":
    main()
