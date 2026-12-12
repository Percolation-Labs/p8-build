#!/usr/bin/env python3
"""p8: a v0 stand-in for the P8 Build core, written in Python so the process can be tried today.

State lives in Git: cards are blobs under refs/p8/cards/, clauses are lines in commit messages.
The event log (.git/p8/events.jsonl) is the only state outside Git's object store.
"""
import argparse, ast, fcntl, fnmatch, json, os, subprocess, sys, time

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

def git(*a, inp=None, check=True, env=None):
    r = subprocess.run(["git", *a], cwd=ROOT, input=inp, capture_output=True, text=True, env=env)
    if check and r.returncode:
        sys.exit("p8: git %s failed: %s" % (" ".join(a), r.stderr.strip()))
    return r

def event(kind, **fields):
    rec = {"t": round(time.time(), 3), "kind": kind, **fields}
    with open(os.path.join(P8DIR, "events.jsonl"), "a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        f.write(json.dumps(rec) + "\n")

def events():
    p = os.path.join(P8DIR, "events.jsonl")
    if not os.path.exists(p):
        return []
    with open(p) as f:
        return [json.loads(l) for l in f if l.strip()]

def schematic():
    with open(os.path.join(ROOT, ".p8", "schematic.json")) as f:
        return json.load(f)

PKG = schematic()["package"]
FORMER = schematic().get("moved_from", [])

def local(path):
    """A path as Git reports it, made relative to the project. None if it lies outside the project."""
    if path.startswith(PREFIX):
        return path[len(PREFIX):]
    for old in FORMER:  # where the project lived earlier in this repository's history
        if path.startswith(old):
            return path[len(old):]
    return None

# ---- board: one card per ref, claimed by compare-and-swap ----
def card_ref(cid):
    return "refs/p8/cards/" + cid

def read_card(cid):
    r = git("rev-parse", "-q", "--verify", card_ref(cid), check=False)
    if r.returncode:
        return None, None
    sha = r.stdout.strip()
    return sha, json.loads(git("cat-file", "-p", sha).stdout)

def write_card(cid, data, old):
    sha = git("hash-object", "-w", "--stdin", inp=json.dumps(data, sort_keys=True)).stdout.strip()
    return git("update-ref", card_ref(cid), sha, old or ZERO, check=False).returncode == 0

def all_cards():
    out = git("for-each-ref", "refs/p8/cards", "--format=%(refname)").stdout.split()
    cards = {}
    for ref in out:
        cid = ref.split("/")[-1]
        cards[cid] = read_card(cid)[1]
    return cards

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
            write_card(c["id"], {**c, "status": "open", "owner": None}, None)
    print("board ready: %d cards" % len(s["cards"]))

def cmd_board(a):
    for cid, c in sorted(all_cards().items()):
        print("%-10s %-6s %-6s %s" % (cid, c["status"], c.get("owner") or "-", c["title"]))

def cmd_claim(a):
    for _ in range(20):
        sha, c = read_card(a.card)
        if c is None:
            sys.exit("p8: no such card " + a.card)
        if c.get("owner") and c["owner"] != a.agent:
            event("occupied", agent=a.agent, card=a.card, holder=c["owner"])
            print("occupied by %s. Delegate to them or take other work." % c["owner"])
            sys.exit(3)
        c["owner"], c["status"] = a.agent, "doing"
        if write_card(a.card, c, sha):
            event("claim", agent=a.agent, card=a.card)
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
    rc, secs, out = run_tests("tests/" + card["module"])
    event("test", agent=a.agent, module=card["module"], rc=rc, secs=secs)
    if rc:
        print("\n".join(out.strip().splitlines()[-25:]))
        sys.exit("p8: contract tests fail, card stays open")
    summary = out.strip().splitlines()[-1] if out.strip() else ""
    if "skipped" in summary or "passed" not in summary:
        sys.exit("p8: contract tests did not all run (%s). A skipped test proves nothing, card stays open" % summary)
    card["status"] = "done"
    write_card(a.card, card, sha)
    event("done", agent=a.agent, card=a.card)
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
    cfg_path = os.path.join(ROOT, ".p8", "config.json")
    cap = json.load(open(cfg_path))["testing"]["cap_per_surface"] if os.path.exists(cfg_path) else None
    if cap:
        for m in s["modules"]:
            p = os.path.join(ROOT, "tests", m["id"], "test_contract.py")
            if os.path.exists(p):
                n = sum(isinstance(x, ast.FunctionDef) and x.name.startswith("test_") for x in ast.parse(open(p).read()).body)
                if n > cap:
                    bad.append("tests/%s: %d gating tests, the cap is %d. Remove or merge one." % (m["id"], n, cap))
    event("check", violations=len(bad))
    print("\n".join(bad) if bad else "schematic and imports agree")
    sys.exit(1 if bad else 0)

def cmd_audit(a):
    cards = all_cards()
    boxes = {}
    for c in cards.values():
        if c.get("owner"):
            boxes.setdefault(c["owner"], []).append(c)
    log = git("log", "--reverse", "--name-only", "--format=@@%h|%an").stdout
    total = leaks = 0
    author = sha = None
    for line in log.splitlines():
        if line.startswith("@@"):
            sha, author = line[2:].split("|")
        elif line.strip() and author in boxes and local(line) is not None:
            total += 1
            if not any(in_box(local(line), c) for c in boxes[author]):
                leaks += 1
                print("LEAK %s %s touched %s" % (sha, author, line))
    print("%d files committed by agents, %d outside their box" % (total, leaks))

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

def cmd_export_board(a):
    """Everything an interface needs to draw the board, as JSON on stdout."""
    s, cards, ev = schematic(), all_cards(), events()
    live, _ = clauses()
    prefix = {m["id"]: m["prefix"] for m in s["modules"]}
    subjects = dict(l.split("|", 1) for l in git("log", "--format=%h|%s").stdout.splitlines())
    claims = [e["t"] for e in ev if e["kind"] == "claim"]
    t0 = min(claims) if claims else None
    rel = lambda t: round(t - t0, 1) if t0 is not None else None
    out_cards = []
    for cid, c in sorted(cards.items()):
        mine = [e for e in ev if e.get("card") == cid]
        tests = [e for e in ev if e["kind"] == "test" and e["module"] == c["module"]]
        first = lambda kind: next((rel(e["t"]) for e in mine if e["kind"] == kind), None)
        out_cards.append({
            "id": cid, "title": c["title"], "module": c["module"], "status": c["status"], "owner": c.get("owner"),
            "box": c["box"], "claimed_at": first("claim"), "done_at": first("done"),
            "commits": [{"sha": e["commit"], "subject": subjects.get(e["commit"], ""), "files": e["files"]} for e in mine if e["kind"] == "commit"],
            "clauses": sorted(k for k in live if k.startswith(prefix[c["module"]] + "-")),
            "tests": {"runs": len(tests), "last_secs": tests[-1]["secs"] if tests else None, "last_passed": (tests[-1]["rc"] == 0) if tests else None},
        })
    boxes = {}
    for c in cards.values():
        if c.get("owner"):
            boxes.setdefault(c["owner"], []).append(c)
    leaks, author = 0, None
    for line in git("log", "--name-only", "--format=@@%an").stdout.splitlines():
        if line.startswith("@@"):
            author = line[2:]
        elif line.strip() and author in boxes and local(line) is not None and not any(in_box(local(line), c) for c in boxes[author]):
            leaks += 1
    waits = [e["waited"] for e in ev if e["kind"] == "commit"]
    words = {"claim": "claimed", "commit": "committed", "done": "closed", "need": "asked for something outside the box on",
             "occupied": "found someone already on"}
    print(json.dumps({
        "project": schematic().get("name", os.path.basename(ROOT)), "generated": time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime()),
        "columns": [{"status": "open", "name": "Open"}, {"status": "doing", "name": "In progress"}, {"status": "done", "name": "Done"}],
        "cards": out_cards,
        "agents": [{"name": n, "cards": [c["id"] for c in cs], "working": any(c["status"] == "doing" for c in cs)} for n, cs in sorted(boxes.items())],
        "measures": {"leaks": leaks, "requests_outside_box": sum(e["kind"] == "need" for e in ev),
                     "occupied": sum(e["kind"] == "occupied" for e in ev), "max_commit_wait_secs": max(waits) if waits else 0,
                     "live_clauses": len(live)},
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
    a = p.parse_args()
    a.fn(a)

if __name__ == "__main__":
    main()
