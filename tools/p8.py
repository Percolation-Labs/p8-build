#!/usr/bin/env python3
"""p8: a v0 stand-in for the P8 Build core, written in Python so the process can be tried today.

State lives in Git. Clauses are lines in commit messages on the trunk. The board is the branch p8-board:
one file per card and one commit per event, so any clone on any device sees the same board.
"""
import argparse, ast, fcntl, fnmatch, json, os, re, subprocess, sys, tempfile, time

def _pre_push():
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

def _git_out(*a):
    r = subprocess.run(["git", *a], capture_output=True, text=True)
    if r.returncode:
        sys.exit("p8: not inside a git repository")
    return r.stdout.strip()

def _root():
    """The project is the nearest folder above the current one that holds .p8/schematic.json."""
    d = os.getcwd()
    while True:
        if os.path.exists(os.path.join(d, ".p8", "schematic.json")):
            return d
        up = os.path.dirname(d)
        if up == d:
            sys.exit("p8: no .p8/schematic.json here or above. Run p8 from inside a project.")
        d = up

TOP = os.path.realpath(_git_out("rev-parse", "--show-toplevel"))
ROOT = os.path.realpath(_root())
PREFIX = "" if ROOT == TOP else os.path.relpath(ROOT, TOP).replace(os.sep, "/") + "/"
P8DIR = os.path.join(_git_out("rev-parse", "--absolute-git-dir"), "p8")
os.makedirs(P8DIR, exist_ok=True)
ZERO = "0" * 40
BOARD = "refs/heads/p8-board"      # the board is a branch, so any clone and any device can read it
REMOTE = "refs/remotes/origin/p8-board"

def git(*a, inp=None, check=True, env=None):
    r = subprocess.run(["git", *a], cwd=ROOT, input=inp, capture_output=True, text=True, env=env)
    if check and r.returncode:
        sys.exit("p8: git %s failed: %s" % (" ".join(a), r.stderr.strip()))
    return r

def schematic():
    with open(os.path.join(ROOT, ".p8", "schematic.json")) as f:
        return json.load(f)

PKG = schematic()["package"]
PROJECT = schematic().get("name", os.path.basename(ROOT))
FORMER = schematic().get("moved_from", [])

# ---- settings: the choices a team makes. Skills read them, the tool enforces them. ----
PARAMS = {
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

def config_path(root=None):
    return os.path.join(root or ROOT, ".p8", "config.json")

def raw_config(root=None):
    p = config_path(root)
    return json.load(open(p)) if os.path.exists(p) else {}

def setting(key, root=None):
    """The value of one setting, or its default. A value outside the choices stops the tool."""
    group, name = key.split(".")
    value = raw_config(root).get(group, {}).get(name, PARAMS[key]["default"])
    choices = PARAMS[key]["choices"]
    ok = value in choices if isinstance(choices, list) else (isinstance(value, int) and not isinstance(value, bool) and value > 0)
    if not ok:
        sys.exit("p8: setting %s is %r. It must be %s." % (key, value, " or ".join(json.dumps(c) for c in choices) if isinstance(choices, list) else choices))
    return value

def local(path):
    """A path as Git reports it, made relative to the project. None if it lies outside the project."""
    if path.startswith(PREFIX):
        return path[len(PREFIX):]
    for old in FORMER:  # where the project lived earlier in this repository's history
        if path.startswith(old):
            return path[len(old):]
    return None

# ---- board: a branch of its own. One file per card, one commit per event. ----
# The subject of each commit is a plain sentence. The body is the event as JSON.
def tip(ref=BOARD):
    r = git("rev-parse", "-q", "--verify", ref, check=False)
    return r.stdout.strip() if r.returncode == 0 else None

def card_path(cid):
    return "%s/cards/%s.json" % (PROJECT, cid)

def blob_at(commit, path):
    if not commit:
        return None
    r = git("rev-parse", "-q", "--verify", "%s:%s" % (commit, path), check=False)
    return r.stdout.strip() if r.returncode == 0 else None

def _commit(parent, files, message, who="p8", when=None):
    """Make a commit on top of parent with these files changed. Touches no working file and no shared index."""
    fd, idx = tempfile.mkstemp(prefix="p8-index-"); os.close(fd); os.unlink(idx)
    env = dict(os.environ, GIT_INDEX_FILE=idx, GIT_AUTHOR_NAME=who, GIT_AUTHOR_EMAIL=who + "@p8.local",
               GIT_COMMITTER_NAME=who, GIT_COMMITTER_EMAIL=who + "@p8.local")
    if when:
        env["GIT_AUTHOR_DATE"] = env["GIT_COMMITTER_DATE"] = "%d +0000" % when
    try:
        git("read-tree", parent if parent else "--empty", env=env)
        for path, sha in files.items():
            git("update-index", "--add", "--cacheinfo", "100644,%s,%s" % (sha, path), env=env)
        tree = git("write-tree", env=env).stdout.strip()
    finally:
        if os.path.exists(idx):
            os.unlink(idx)
    args = ["commit-tree", tree, "-m", message] + (["-p", parent] if parent else [])
    return git(*args, env=env).stdout.strip()

SAY = {"claim": "{agent} claimed {card}", "done": "{agent} closed {card}", "commit": "{agent} committed {commit} on {card}",
       "need": "{agent} asked for {path}", "occupied": "{agent} found {holder} already on {card}",
       "test": "{agent} ran the {module} tests", "check": "schematic check, {violations} problems",
       "unowned_dirty": "{agent} saw changes in no box", "open": "card {card} opened",
       "setting": "setting {key} is now {value}", "pr": "pull request {name}: {title}",
       "break_found": "the break was traced to commit {commit}",
       "follow": "the workspace followed main on origin to {onto}",
       "decision": "{agent} decided: {what}", "parked": "card {card} moved to the roadmap", "verified": "{agent} verified the work locally in {secs}s", "retro": "retro held, {items} items reviewed"}

def record(kind, _files=None, _guard=None, **fields):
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
        new = _commit(parent, _files or {}, msg, who=fields.get("agent") or "p8")
        if git("update-ref", BOARD, new, parent or ZERO, check=False).returncode == 0:
            return True
        time.sleep(0.01)
    sys.exit("p8: the board kept changing, gave up")

def event(kind, **fields):
    record(kind, **fields)

def events():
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

def read_card(cid):
    sha = blob_at(tip(), card_path(cid))
    if not sha:
        return None, None
    return sha, json.loads(git("cat-file", "-p", sha).stdout)

def write_card(cid, data, old, kind, **fields):
    """Change a card only if it still is what the caller read. That is the claim."""
    sha = git("hash-object", "-w", "--stdin", inp=json.dumps(data, sort_keys=True, indent=1) + "\n").stdout.strip()
    return record(kind, _files={card_path(cid): sha}, _guard=lambda t: blob_at(t, card_path(cid)) == old, card=cid, **fields)

def all_cards():
    t = tip()
    if not t:
        return {}
    names = git("ls-tree", "--full-tree", "--name-only", t, "%s/cards/" % PROJECT, check=False).stdout.split()
    return {os.path.basename(n)[:-5]: read_card(os.path.basename(n)[:-5])[1] for n in names}

# ---- sync: the same board on every device ----
def has_origin():
    return not os.environ.get("P8_OFFLINE") and git("remote", "get-url", "origin", check=False).returncode == 0

def sync(quiet=True):
    """Bring in the board from origin, replay what only this device has on top of it, and push. Returns dropped events."""
    if not has_origin():
        return []
    dropped = []
    for _ in range(5):
        f = git("fetch", "-q", "origin", "+refs/heads/p8-board:" + REMOTE, check=False)
        theirs, mine = tip(REMOTE) if f.returncode == 0 else None, tip()
        if f.returncode and "couldn't find remote ref" not in f.stderr:
            print("p8: could not reach origin, working on the local board")
            return dropped
        if theirs and mine != theirs:
            if not mine or git("merge-base", "--is-ancestor", mine, theirs, check=False).returncode == 0:
                if git("update-ref", BOARD, theirs, mine or ZERO, check=False).returncode:
                    continue
            elif git("merge-base", "--is-ancestor", theirs, mine, check=False).returncode:
                # both sides moved. Replay my events on theirs. An event loses if its card changed over there.
                base = git("merge-base", mine, theirs, check=False).stdout.strip()
                new = theirs
                for c in git("rev-list", "--reverse", ("%s..%s" % (base, mine)) if base else mine).stdout.split():
                    msg = git("log", "-1", "--format=%B", c).stdout
                    who, when = git("log", "-1", "--format=%an|%at", c).stdout.strip().split("|")
                    files, lost = {}, False
                    for line in git("diff-tree", "-r", "--no-commit-id", "--root", c).stdout.splitlines():
                        meta, path = line.split("\t")
                        before, after = meta.split()[2], meta.split()[3]
                        was = blob_at(new, path) or ZERO
                        if was != before:
                            lost = True
                        files[path] = after
                    if lost:
                        dropped.append(msg.splitlines()[0])
                        continue
                    new = _commit(new, files, msg, who=who, when=int(when))
                if git("update-ref", BOARD, new, mine, check=False).returncode:
                    continue
        if not tip() or tip() == tip(REMOTE):
            return dropped
        p = git("push", "-q", "origin", BOARD + ":" + BOARD, check=False)
        if p.returncode == 0:
            git("update-ref", REMOTE, tip())
            return dropped
        if "rejected" not in p.stderr and "fetch first" not in p.stderr:
            print("p8: could not push the board: " + (p.stderr.strip().splitlines() or ["unknown error"])[-1])
            return dropped
    print("p8: the board on origin kept moving, try p8 sync again")
    return dropped

def in_box(path, card):
    return any(fnmatch.fnmatch(path, pat) for pat in card["box"])

def owner_of(path, cards):
    for cid, c in cards.items():
        if in_box(path, c):
            return cid, c.get("owner")
    return None, None

# ---- clauses: read from commit messages, oldest first ----
def clauses():
    log = git("log", "--reverse", "--format=%H%n%B%n==END==").stdout
    live, dead = {}, {}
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
def cmd_init_board(a):
    s = schematic()
    for c in s["cards"]:
        sha, cur = read_card(c["id"])
        if cur is None:
            write_card(c["id"], {**c, "status": "open", "owner": None}, None, "open")
    sync()
    print("board ready: %d cards" % len(s["cards"]))

def cmd_board(a):
    sync()
    cards = {k: c for k, c in all_cards().items() if c["status"] != "parked"}
    for cid, c in sorted(cards.items()):
        print("%-18s %-6s %-10s %s" % (cid, c["status"], c.get("owner") or "-", c["title"]))
    idle = [cid for cid, c in cards.items() if c["status"] == "open"]
    if idle:
        print("idle: %s. A card on the board should be in someone's hands. Claim it, or park it on the roadmap with p8 park." % ", ".join(sorted(idle)))

def cmd_park(a):
    """Take a card off the board. Work that nobody is doing now belongs on the roadmap, not on the board."""
    sha, c = read_card(a.card)
    if c is None:
        sys.exit("p8: no such card " + a.card)
    if c["status"] == "doing":
        sys.exit("p8: %s holds that card. It is in progress, so it stays on the board." % c.get("owner"))
    c["status"], c["owner"] = "parked", None
    write_card(a.card, c, sha, "parked", why=a.why)
    sync()
    print("parked %s. Add it to ROADMAP.md with the reason it waits." % a.card)

def cmd_claim(a):
    sync()
    for _ in range(20):
        sha, c = read_card(a.card)
        if c is None:
            sys.exit("p8: no such card " + a.card)
        if c.get("owner") and c["owner"] != a.agent:
            event("occupied", agent=a.agent, card=a.card, holder=c["owner"])
            print("occupied by %s. Delegate to them or take other work." % c["owner"])
            sys.exit(3)
        c["owner"], c["status"] = a.agent, "doing"
        if write_card(a.card, c, sha, "claim", agent=a.agent):
            sync()  # if another device claimed it first, my claim is dropped here
            holder = read_card(a.card)[1].get("owner")
            if holder != a.agent:
                event("occupied", agent=a.agent, card=a.card, holder=holder)
                print("occupied by %s. Delegate to them or take other work." % holder)
                sys.exit(3)
            print("claimed %s. Your box:" % a.card)
            for pat in c["box"]:
                print("  " + pat)
            return
        time.sleep(0.05)
    sys.exit("p8: could not claim, the card kept changing")

def cmd_who(a):
    cid, owner = owner_of(a.path, all_cards())
    print("%s is in the box of card %s, held by %s" % (a.path, cid, owner) if cid else "%s is in no box. It belongs to the design stage." % a.path)

def cmd_need(a):
    cid, owner = owner_of(a.path, all_cards())
    event("need", agent=a.agent, path=a.path, why=a.why, card=cid, holder=owner)
    print("logged. %s belongs to %s. Do not edit it. Work around it or stop and report." % (a.path, owner or "the design stage"))

def changed_paths():
    out = git("status", "--porcelain", "-uall").stdout.splitlines()
    paths = [local(l[3:].split(" -> ")[-1].strip('"')) for l in out if l.strip()]
    return [p for p in paths if p is not None]

def cmd_commit(a):
    sha, card = read_card(a.card)
    if card is None or card.get("owner") != a.agent:
        sys.exit("p8: %s does not hold card %s" % (a.agent, a.card))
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
    env = dict(os.environ, GIT_AUTHOR_NAME=a.agent, GIT_AUTHOR_EMAIL=a.agent + "@p8.local",
               GIT_COMMITTER_NAME=a.agent, GIT_COMMITTER_EMAIL=a.agent + "@p8.local")
    git("add", "--", *mine)
    git("commit", "-q", "-m", msg, "--", *mine, env=env)
    head = git("rev-parse", "--short", "HEAD").stdout.strip()
    event("commit", agent=a.agent, card=a.card, commit=head, files=len(mine), waited=waited)
    print("committed %s: %d files" % (head, len(mine)))

def run_tests(target):
    t0 = time.time()
    r = subprocess.run([sys.executable, "-m", "pytest", "-q", "-x", target], cwd=ROOT, capture_output=True, text=True)
    return r.returncode, round(time.time() - t0, 2), (r.stdout + r.stderr)

def cmd_test(a):
    rc, secs, out = run_tests("tests/" + a.module)
    event("test", agent=a.agent, module=a.module, rc=rc, secs=secs)
    print("\n".join(out.strip().splitlines()[-25:]))
    sys.exit(rc)

def cmd_done(a):
    sha, card = read_card(a.card)
    if card is None or card.get("owner") != a.agent:
        sys.exit("p8: %s does not hold card %s" % (a.agent, a.card))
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

def module_of(path):
    parts = path.split("/")
    return parts[1] if len(parts) > 2 and parts[0] == PKG else None

def cmd_check(a):
    s = schematic()
    arrows = {(x, y) for x, y in s["arrows"]}
    aspects = {m["id"] for m in s["modules"] if m["layer"] == "aspect"}
    bad = []
    for dirpath, _, files in os.walk(os.path.join(ROOT, PKG)):
        for fn in files:
            if not fn.endswith(".py"):
                continue
            rel = os.path.relpath(os.path.join(dirpath, fn), ROOT)
            me = module_of(rel)
            if me is None:
                continue
            try:
                tree = ast.parse(open(os.path.join(ROOT, rel)).read())
            except SyntaxError as e:
                bad.append("%s: does not parse (%s)" % (rel, e.msg)); continue
            for node in ast.walk(tree):
                names = []
                if isinstance(node, ast.Import):
                    names = [n.name for n in node.names]
                elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
                    names = [node.module]
                for name in names:
                    if name.split(".")[0] == "fakes":
                        bad.append("%s: imports a fake (%s)" % (rel, name))
                    if not name.startswith(PKG + "."):
                        continue
                    target = name.split(".")[1]
                    if target == me:
                        continue
                    if target not in aspects and (me, target) not in arrows:
                        bad.append("%s: imports %s but the schematic has no arrow %s -> %s" % (rel, name, me, target))
                    elif name != "%s.%s.interface" % (PKG, target):
                        bad.append("%s: reaches behind the interface of %s (%s)" % (rel, target, name))
    cap = setting("testing.cap_per_surface")
    if cap:
        for m in s["modules"]:
            p = os.path.join(ROOT, "tests", m["id"], "test_contract.py")
            if os.path.exists(p):
                n = sum(isinstance(x, ast.FunctionDef) and x.name.startswith("test_") for x in ast.parse(open(p).read()).body)
                if n > cap:
                    bad.append("tests/%s: %d gating tests, the cap is %d. Remove or merge one." % (m["id"], n, cap))
    bad += quality_problems()
    if not os.environ.get("P8_NO_RECORD"):  # a build or a bisect step checks many times and must not fill the board
        event("check", violations=len(bad))
    print("\n".join(bad) if bad else "schematic and imports agree")
    sys.exit(1 if bad else 0)

BRANCHES = (ast.If, ast.For, ast.While, ast.Try, ast.With, ast.BoolOp, ast.IfExp, ast.ExceptHandler, ast.comprehension)

def quality_problems():
    """Typing and size rules from the quality settings, checked on every function in the package. No model involved."""
    q = {k.split(".")[1]: setting(k) for k in PARAMS if k.startswith("quality.")}
    bad = []
    for dirpath, _, files in os.walk(os.path.join(ROOT, PKG)):
        for fn in sorted(files):
            if not fn.endswith(".py"):
                continue
            rel = os.path.relpath(os.path.join(dirpath, fn), ROOT)
            try:
                tree = ast.parse(open(os.path.join(ROOT, rel)).read())
            except SyntaxError:
                continue
            for f in ast.walk(tree):
                if not isinstance(f, (ast.FunctionDef, ast.AsyncFunctionDef)):
                    continue
                where = "%s:%d %s" % (rel, f.lineno, f.name)
                if q.get("typed"):
                    args = f.args.posonlyargs + f.args.args + f.args.kwonlyargs + [x for x in (f.args.vararg, f.args.kwarg) if x]
                    missing = [x.arg for x in args if x.annotation is None and x.arg not in ("self", "cls")]
                    if missing:
                        bad.append("%s: no type on %s" % (where, ", ".join(missing)))
                    if f.returns is None:
                        bad.append("%s: no return type" % where)
                lines = f.end_lineno - f.lineno + 1
                if q.get("max_function_lines") and lines > q["max_function_lines"]:
                    bad.append("%s: %d lines, the limit is %d" % (where, lines, q["max_function_lines"]))
                branches = sum(isinstance(n, BRANCHES) for n in ast.walk(f))
                if q.get("max_branches") and branches > q["max_branches"]:
                    bad.append("%s: %d branches, the limit is %d" % (where, branches, q["max_branches"]))
    return bad

def box_leaks():
    """Files committed outside the box of the card the commit names. Only commits made through p8 commit carry a
    Card line, so only those are judged. Returns (files judged, list of leaks)."""
    cards = all_cards()
    log = git("log", "--reverse", "--name-only", "--format=@@%h|%an|%(trailers:key=Card,valueonly,separator=%x2C)").stdout
    total, leaks, card, sha, author = 0, [], None, None, None
    for line in log.splitlines():
        if line.startswith("@@"):
            sha, author, cid = line[2:].split("|", 2)
            card = cards.get(cid.strip())
        elif line.strip() and card and local(line) is not None:
            total += 1
            if not in_box(local(line), card):
                leaks.append((sha, author, line))
    return total, leaks

def cmd_audit(a):
    total, leaks = box_leaks()
    for sha, author, path in leaks:
        print("LEAK %s %s touched %s" % (sha, author, path))
    print("%d files committed by agents, %d outside their box" % (total, len(leaks)))

def cmd_events(a):
    ev = events()
    counts = {}
    for e in ev:
        counts[e["kind"]] = counts.get(e["kind"], 0) + 1
    print(json.dumps(counts, sort_keys=True))
    for e in ev:
        if e["kind"] in ("need", "occupied", "unowned_dirty"):
            print(json.dumps(e))
    waits = [e["waited"] for e in ev if e["kind"] == "commit"]
    if waits:
        print("commit lock waits: max %.3fs, total %.3fs over %d commits" % (max(waits), sum(waits), len(waits)))

def cmd_settings(a):
    for key, p in PARAMS.items():
        print("%s = %s" % (key, json.dumps(setting(key))))
        print("    %s" % p["means"])
        print("    enforced by: %s" % p["enforced"])

def cmd_set(a):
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

def cmd_guard(a):
    hooks = os.path.join(_git_out("rev-parse", "--absolute-git-dir"), "hooks")
    os.makedirs(hooks, exist_ok=True)
    path = os.path.join(hooks, "pre-push")
    with open(path, "w") as f:
        f.write(HOOK % os.path.abspath(__file__))
    os.chmod(path, 0o755)
    print("guard installed: a push to main is refused while delivery.pull_requests is true")

ADR_SECTIONS = ["## Context", "## Decision", "## Consequences", "## Alternatives rejected"]

def cmd_pr(a):
    """Push the work as a branch. The description of the pull request is written in ADR language and is checked here.
    It is not kept as a file in the repository: the pull request is where a decision is recorded."""
    if not a.title.startswith("ADR: "):
        sys.exit("p8: a pull request title starts with 'ADR: ' and states the decision")
    body = open(a.body).read()
    missing = [h for h in ADR_SECTIONS if h not in body]
    empty = [h for h in ADR_SECTIONS if h in body and not body.split(h, 1)[1].split("\n## ", 1)[0].strip()]
    if missing or empty:
        sys.exit("p8: the description needs text under each of: %s. Missing or empty: %s" % (", ".join(ADR_SECTIONS), ", ".join(missing + empty)))
    if not any(e["kind"] == "verified" and e.get("tree") == tree_of("HEAD") for e in events()):
        sys.exit("p8: this exact work has not been verified. Run p8 verify first. The trunk build is not there to catch what you could have caught.")
    branch = "pr/" + a.name
    # The decision goes into Git inside the message of the last commit of the pull request, as a block that starts
    # "Decision:". A commit of its own with no file changed was tried first and the host dropped it on a rebase merge.
    head = tip("HEAD")
    msg = git("log", "-1", "--format=%B", head).stdout.rstrip("\n")
    if "\nDecision: " not in msg:
        if git("branch", "-r", "--contains", head).stdout.strip():
            sys.exit("p8: the last commit is already on origin, so its message cannot carry the decision. Commit the work this decision delivers first.")
        paras = msg.split("\n\n")
        tail = paras[-1].splitlines()
        trailers = len(paras) > 1 and all(re.match(r"^[A-Za-z-]+: ", l) for l in tail)
        block = "Decision: %s\n\n%s" % (a.title[5:], body.strip())
        paras = paras[:-1] + [block, paras[-1]] if trailers else paras + [block]
        who, mail, when = git("log", "-1", "--format=%an|%ae|%at", head).stdout.strip().split("|")
        env = dict(os.environ, GIT_AUTHOR_NAME=who, GIT_AUTHOR_EMAIL=mail, GIT_AUTHOR_DATE=when + " +0000",
                   GIT_COMMITTER_NAME=who, GIT_COMMITTER_EMAIL=mail, GIT_COMMITTER_DATE=when + " +0000")
        parents = [x for p_ in git("log", "-1", "--format=%P", head).stdout.split() for x in ("-p", p_)]
        new = git("commit-tree", tree_of(head), *parents, "-m", "\n\n".join(paras) + "\n", env=env).stdout.strip()
        git("update-ref", "-m", "p8 pr decision", "HEAD", new, head)
    if has_origin():
        base = tip("refs/remotes/origin/main")
        git("push", "-q", "origin", "HEAD:refs/heads/" + branch)
        url = git("remote", "get-url", "origin").stdout.strip()
        url = url[:-4] if url.endswith(".git") else url
        print("pushed %s" % branch)
        print("open: %s/compare/main...%s?expand=1" % (url, branch))
    else:
        git("update-ref", "refs/heads/" + branch, "HEAD")
        print("no origin, so the branch %s was made locally" % branch)
    event("pr", name=a.name, title=a.title, branch=branch)
    sync()

def cmd_find_break(a):
    """Which commit broke the tests. Git bisect does the search in a spare worktree, so the shared directory is untouched."""
    good = a.good or git("rev-list", "--max-parents=0", "HEAD").stdout.split()[0]
    work = tempfile.mkdtemp(prefix="p8-bisect-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, "HEAD")
    run = lambda *c: subprocess.run(["git", *c], cwd=work, capture_output=True, text=True)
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

def tree_of(commit):
    return git("rev-parse", commit + "^{tree}").stdout.strip()

def cmd_follow(a):
    """Bring the workspace's main in step with main on origin after a pull request has landed.
    No working file is touched. Local commits that origin does not have yet are replayed on top."""
    if not has_origin():
        sys.exit("p8: no origin to follow")
    git("fetch", "-q", "origin", "+refs/heads/main:refs/remotes/origin/main")
    mine, theirs = tip("HEAD"), tip("refs/remotes/origin/main")
    if mine == theirs or git("merge-base", "--is-ancestor", theirs, mine, check=False).returncode == 0:
        print("main already holds everything on origin")
        return
    base = git("merge-base", mine, theirs, check=False).stdout.strip()
    local = git("rev-list", "--first-parent", ("%s..%s" % (base, mine)) if base else mine).stdout.split()
    want = tree_of(theirs)
    delivered = next((c for c in local if tree_of(c) == want), None)
    if delivered is None and tree_of(base or mine) != want and local:
        sys.exit("p8: main on origin holds work this workspace never delivered. Following that needs a real merge, which v0 does not do in a shared directory.")
    new = theirs
    later = local[:local.index(delivered)] if delivered else local
    for c in reversed(later):  # the same trees on a new parent, so files and index stay as they are
        who, mail, when = git("log", "-1", "--format=%an|%ae|%at", c).stdout.strip().split("|")
        env = dict(os.environ, GIT_AUTHOR_NAME=who, GIT_AUTHOR_EMAIL=mail, GIT_AUTHOR_DATE=when + " +0000",
                   GIT_COMMITTER_NAME=who, GIT_COMMITTER_EMAIL=mail, GIT_COMMITTER_DATE=when + " +0000")
        new = git("commit-tree", tree_of(c), "-p", new, "-m", git("log", "-1", "--format=%B", c).stdout, env=env).stdout.strip()
    if tree_of(new) != tree_of(mine):
        sys.exit("p8: following would change files in the shared directory, so nothing was moved")
    git("update-ref", "-m", "p8 follow", "HEAD", new, mine)
    event("follow", onto=theirs[:8], replayed=len(later))
    print("main now sits on origin (%s) with %d local commits replayed on top" % (theirs[:8], len(later)))

def cmd_verify(a):
    """What a contributor owes before delivering: the schematic check and the project's tests, on their own machine,
    inside the time budget. It tests the committed work in a spare checkout, never the working directory, so what is
    verified is exactly what will be delivered. Nothing here runs on a pull request or a branch."""
    budget = setting("testing.local_budget_secs")
    head = tip("HEAD")
    work = tempfile.mkdtemp(prefix="p8-verify-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, head)
    where = os.path.join(work, PREFIX) if PREFIX else work
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
    try:
        chk = subprocess.run([sys.executable, os.path.abspath(__file__), "check"], cwd=where, capture_output=True, text=True, env=env)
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

def cmd_decide(a):
    """An agent records a choice it made on its own, so the supervisor can review it at the retro."""
    event("decision", agent=a.agent, what=a.what, why=a.why)
    sync()
    print("recorded. Carry on.")

def cmd_retro(a):
    """What to bring to the meeting between the supervisor and the agents: everything since the last retro."""
    ev = events()
    last = max([i for i, e in enumerate(ev) if e["kind"] == "retro"], default=-1)
    since = ev[last + 1:]
    groups = [("Decisions agents made", "decision", lambda e: "%s: %s. Why: %s" % (e["agent"], e["what"], e["why"])),
              ("Requests outside a box", "need", lambda e: "%s wanted %s. Why: %s" % (e["agent"], e["path"], e["why"])),
              ("Cards found occupied", "occupied", lambda e: "%s found %s on %s" % (e["agent"], e.get("holder"), e["card"])),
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

def cmd_sync(a):
    dropped = sync()
    for d in dropped:
        print("dropped, the card had changed on origin: " + d)
    print("board is in step with origin" if has_origin() else "no origin, the board is local only")

def box_overlaps(cards):
    """For each card still in play, the other such cards whose boxes take in some of the same files. Each one is a
    collision known in advance. A box also holds files that do not exist yet, so every pattern is tried as a sample path."""
    play = {k: c for k, c in cards.items() if c["status"] != "done"}
    files = [local(f) for f in git("ls-files").stdout.splitlines() if local(f) is not None]
    files += [p.replace("*", "new") for c in play.values() for p in c["box"]]
    held = {k: {f for f in files if in_box(f, c)} for k, c in play.items()}
    return {k: [{"card": o, "owner": play[o].get("owner"), "files": len(held[k] & held[o]), "example": sorted(held[k] & held[o])[0]}
                for o in sorted(play) if o != k and held[k] & held[o]] for k in play}

def card_view(cid, c, s, ev, live_clauses, subjects, rel, overlaps):
    """One card as an interface needs it: who, what, where it sits in the schematic and what it touches."""
    mine = [e for e in ev if e.get("card") == cid]
    tests = [e for e in ev if e["kind"] == "test" and e["module"] == c["module"]]
    first = lambda kind: next((rel(e["t"]) for e in mine if e["kind"] == kind), None)
    module = next((m for m in s["modules"] if m["id"] == c["module"]), {})
    return {
        "id": cid, "title": c["title"], "module": c["module"], "status": c["status"], "owner": c.get("owner"),
        "box": c["box"], "claimed_at": first("claim"), "done_at": first("done"), "layer": module.get("layer"),
        "uses": sorted(y for x, y in s["arrows"] if x == c["module"]),
        "used_by": sorted(x for x, y in s["arrows"] if y == c["module"]), "overlaps": overlaps.get(cid, []),
        "commits": [{"sha": e["commit"], "subject": subjects.get(e["commit"], ""), "files": e["files"]} for e in mine if e["kind"] == "commit"],
        "clauses": sorted(k for k in live_clauses if k.startswith(module.get("prefix", "?") + "-")),
        "tests": {"runs": len(tests), "last_secs": tests[-1]["secs"] if tests else None, "last_passed": (tests[-1]["rc"] == 0) if tests else None},
    }

def cmd_export_board(a):
    """Everything an interface needs to draw the board, as JSON on stdout."""
    sync()
    s, ev = schematic(), events()
    cards = {k: c for k, c in all_cards().items() if c["status"] != "parked"}
    live_clauses, _ = clauses()
    subjects = dict(l.split("|", 1) for l in git("log", "--format=%h|%s").stdout.splitlines())
    claims = [e["t"] for e in ev if e["kind"] == "claim"]
    t0 = min(claims) if claims else None
    rel = lambda t: round(t - t0, 1) if t0 is not None else None
    overlaps = box_overlaps(cards)
    holders = {}
    for c in cards.values():
        if c.get("owner"):
            holders.setdefault(c["owner"], []).append(c)
    waits = [e["waited"] for e in ev if e["kind"] == "commit"]
    words = {"claim": "claimed", "commit": "committed", "done": "closed", "need": "asked for something outside the box on",
             "occupied": "found someone already on", "decision": "decided something on their own"}
    print(json.dumps({
        "project": PROJECT, "generated": time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()),
        "columns": [{"status": "open", "name": "Open"}, {"status": "doing", "name": "In progress"}, {"status": "done", "name": "Done"}],
        "cards": [card_view(cid, c, s, ev, live_clauses, subjects, rel, overlaps) for cid, c in sorted(cards.items())],
        "agents": [{"name": n, "cards": [c["id"] for c in cs if c["status"] == "doing"], "working": any(c["status"] == "doing" for c in cs)}
                   for n, cs in sorted(holders.items())],
        "measures": {"leaks": len(box_leaks()[1]), "requests_outside_box": sum(e["kind"] == "need" for e in ev),
                     "occupied": sum(e["kind"] == "occupied" for e in ev), "max_commit_wait_secs": max(waits) if waits else 0,
                     "live_clauses": len(live_clauses), "decisions": sum(e["kind"] == "decision" for e in ev),
                     "known_overlaps": sum(len(v) for v in overlaps.values()) // 2},
        "activity": [{"at": rel(e["t"]), "agent": e["agent"], "what": words[e["kind"]], "card": e.get("card")}
                     for e in ev if e["kind"] in words],
    }, indent=1))

def cmd_clauses(a):
    live, dead = clauses()
    for c in sorted(live.values(), key=lambda c: c["id"]):
        print("%-7s %s" % (c["id"], c["text"]))
    print("%d live, %d superseded" % (len(live), len(dead)))

def main():
    p = argparse.ArgumentParser(prog="p8")
    sub = p.add_subparsers(dest="cmd", required=True)
    def add(name, fn, *args):
        sp = sub.add_parser(name)
        for arg, kw in args:
            sp.add_argument(arg, **kw)
        sp.set_defaults(fn=fn)
    A = ("--agent", {"required": True})
    add("init-board", cmd_init_board)
    add("board", cmd_board)
    add("park", cmd_park, ("card", {}), ("--why", {"required": True}))
    add("claim", cmd_claim, ("card", {}), A)
    add("who", cmd_who, ("path", {}))
    add("need", cmd_need, ("path", {}), A, ("--why", {"required": True}))
    add("commit", cmd_commit, ("card", {}), A, ("-m", {"dest": "message", "required": True}), ("--clauses", {"default": ""}))
    add("test", cmd_test, ("module", {}), A)
    add("done", cmd_done, ("card", {}), A)
    add("check", cmd_check)
    add("audit", cmd_audit)
    add("events", cmd_events)
    add("clauses", cmd_clauses)
    add("export-board", cmd_export_board)
    add("sync", cmd_sync)
    add("find-break", cmd_find_break, ("--good", {"default": None}), ("--tests", {"default": "tests"}))
    add("follow", cmd_follow)
    add("verify", cmd_verify, ("--agent", {"default": "p8"}))
    add("decide", cmd_decide, A, ("--what", {"required": True}), ("--why", {"required": True}))
    add("retro", cmd_retro, ("--close", {"action": "store_true"}))
    add("settings", cmd_settings)
    add("set", cmd_set, ("key", {}), ("value", {}))
    add("guard", cmd_guard)
    add("pr", cmd_pr, ("name", {}), ("--title", {"required": True}), ("--body", {"required": True}))
    a = p.parse_args()
    a.fn(a)

if __name__ == "__main__":
    main()
