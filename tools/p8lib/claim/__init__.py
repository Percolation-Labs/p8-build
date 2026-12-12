"""What an agent does with a card: claim it, grow it, commit inside it, close it."""
from __future__ import annotations

import fcntl, os, subprocess, sys, time

from p8lib.gitio import Args, P8DIR, ROOT, git, identity, schematic
from p8lib.record import Card, all_cards, event, events, held_card, read_card, write_card
from p8lib.sync import sync
from p8lib.jurisdiction import GROUPS, box_leaks, box_of, changed, changed_paths, declares_jurisdiction, delta, in_box, module_of_path, owner_of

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

def cmd_audit(a: Args) -> None:
    """Every file an agent committed outside the box of the card its commit names."""
    total, leaks = box_leaks()
    for sha, author, path in leaks:
        print("LEAK %s %s touched %s" % (sha, author, path))
    print("%d files committed by agents, %d outside their box" % (total, len(leaks)))

def cmd_decide(a: Args) -> None:
    """An agent records a choice it made on its own, so the supervisor can review it at the retro."""
    event("decision", agent=a.agent, what=a.what, why=a.why)
    sync()
    print("recorded. Carry on.")
