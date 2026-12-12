"""What an agent does with a card: claim it, grow it, commit inside it, close it."""
from __future__ import annotations

import fcntl, os, subprocess, sys, tempfile, time

from p8lib.gitio import Args, P8DIR, PREFIX, ROOT, ZERO, commit_at, git, identity, schematic, tip
from p8lib.record import Card, all_cards, event, held_card, read_card, write_card
from p8lib.record.needs import needs, tally
from p8lib.sync import sync
from p8lib.delivery import Verdict, verified
from p8lib.delivery.finished import closed, put_only, returned
from p8lib.settings import setting
from p8lib.jurisdiction import Change, GROUPS, box_leaks, box_of, declares_jurisdiction, delta, in_box, module_of_path, nested_in, owner_of
from p8lib.claim.cheaply import refuse_cheaply, verifying
from p8lib.claim.flags import flags, notes
from p8lib.claim.founding import card_lines, drawn, refuse_unfounded
from p8lib.claim.parking import handed_back_line
from p8lib.claim.joining import open_join
from p8lib.claim.holding import fault_lines, held_elsewhere, owes_commit, refuse_held, solely_held, take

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
        elif cur.get("no_commit") != c.get("no_commit") or ("surface" in c and (cur.get("surface") != surface_of(c, cur) or "box" in cur)):
            cur = {k: v for k, v in cur.items() if k not in ("box", "no_commit")}  # the schematic is the source
            if "surface" in c:
                cur["surface"] = surface_of(c, cur)
            if c.get("no_commit"):
                cur["no_commit"] = c["no_commit"]
            write_card(c["id"], cur, sha, "rebox")
    sync()
    print("board ready: %d cards" % len(s["cards"]))

def cmd_board(a: Args) -> None:
    """The cards on the board with their holders, then a fault line for everything that waits on someone: a module
    with two holders, a card in hand past flow.card_minutes, an open card nobody has and a need nobody took in time.
    Under a card: what closes it when it is in play, the card it is queued behind, or the cards it waits on."""
    sync()
    cards = {k: c for k, c in all_cards().items() if c.get("status") != "parked"}
    found = needs()
    attached = tally(found)
    s = schematic()
    for cid, c in sorted(cards.items()):
        asked = " [needs %d, answered %d]" % attached[cid] if cid in attached else ""
        print("%-18s %-6s %-10s %s%s" % (cid, c.get("status"), c.get("owner") or "-", c.get("title"), asked))
        for note in notes(cid, c, cards, drawn(cid, s).get("accept")):
            print("    " + note)
    for line in flags(cards, found, time.time()):
        print(line)

def occupied(a: Args, holder: str | None) -> None:
    """Record that a card was found in other hands, say so and end with status 3."""
    event("occupied", agent=a.agent, card=a.card, holder=holder)
    print("occupied by %s. Delegate to them or take other work." % holder)
    sys.exit(3)

def cmd_claim(a: Args) -> None:
    """Take a card, and with it every module in its surface. The first claim to reach the board holds it and any other
    is told who does. It is refused while a card in play holds one of its modules: a module has one holder at a time, and while the founding
    is not accepted and the card is drawn after it. The claim prints what the card says: what to do, its rule and what closes it."""
    refuse_unfounded(a.card, schematic())
    sync()
    for _ in range(20):
        sha, c = read_card(a.card)
        if c is None:
            sys.exit("p8: no such card " + a.card)
        if c.get("owner") and c["owner"] != a.agent:
            occupied(a, c["owner"])
        held = held_elsewhere(a.card, c.get("surface", []), all_cards())
        if held:
            event("occupied", agent=a.agent, card=held[0].card, holder=held[0].holder, module=held[0].module, wanted=a.card)
            refuse_held(a, held)
        if c.pop("waits_on", None):
            c["resumed"] = time.time()  # a card that waited is in hand from now, not from its first claim
        c["owner"], c["status"] = a.agent, "doing"
        if take(a, c, sha, "claim", c.get("surface", [])):
            sync()  # if another device claimed it first, my claim is dropped here
            holder = (read_card(a.card)[1] or {}).get("owner")
            if holder != a.agent:
                occupied(a, holder)
            print("claimed %s. Your box:" % a.card)
            print("\n".join(["  " + pat for pat in box_of(c) + fault_lines(all_cards(), a.card)]
                            + handed_back_line(c) + card_lines(drawn(a.card, schematic()))))
            return
        time.sleep(0.05)
    sys.exit("p8: could not claim, the card kept changing")

def cmd_extend(a: Args) -> None:
    """Grow the surface of a card you hold by one module. It takes a module, never a path. It is granted at once
    when no other card in someone's hands has that module, and refused when one does, with who holds it. Either way
    it is recorded: an extension is a boundary that was drawn too small."""
    sha, card = held_card(a.card, a.agent)
    if "surface" not in card:
        sys.exit("p8: card %s has no surface. Its schematic still uses pattern boxes, and a box grows by module only." % a.card)
    if a.module not in [m["id"] for m in schematic()["modules"]]:
        sys.exit("p8: no module %s in the schematic. p8 extend takes a module, never a path. A file that belongs to no module is a hole "
                 "in the schematic: record it with p8 need .p8/schematic.json --agent %s --why \"...\"" % (a.module, a.agent))
    held = held_elsewhere(a.card, [a.module], all_cards())
    if held:
        event("extend", agent=a.agent, card=a.card, module=a.module, why=a.why, granted=False, other=held[0].card, holder=held[0].holder)
        sync()
        refuse_held(a, held)
    if a.module not in card["surface"]:
        card["extended"] = card.get("extended", []) + [a.module]
        card["surface"] = card["surface"] + [a.module]
    if not take(a, card, sha, "extend", [a.module], module=a.module, why=a.why, granted=True):
        sys.exit("p8: the card or the module's holder changed meanwhile, try again")
    sync()
    print("extended %s. Your box:" % a.card)
    for line in box_of(card):
        print("  " + line)

def cmd_who(a: Args) -> None:
    """Where a path falls: its module, and the card and holder if a card has that module in its surface."""
    cid, owner = owner_of(a.path, all_cards())
    held = "card %s, held by %s" % (cid, owner) if cid else "no card"
    if nested_in(a.path):
        print("%s: inside the nested project %s. Its own modules and cards hold it, and no card of this project can. Run p8 from that folder." % (a.path, nested_in(a.path)))
    elif not declares_jurisdiction(schematic()):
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

def changed_in(groups: dict[str, list[Change]]) -> list[str]:
    """Every changed file of the project, read off the one look at the folder a command takes. A command asks the
    folder what changed once and answers every question from that, so two questions can never disagree."""
    return sorted(c.path for g in groups.values() for c in g)

def refuse_unheld(a: Args, groups: dict[str, list[Change]]) -> None:
    """Name every changed file that no commit may take: one in no module, and one in a module nobody holds. They
    stop the commit unless the agent said to leave them, because work that needs them would not build from a clean copy."""
    if not groups["hole"] and not groups["free"]:
        return
    event("unowned_dirty", agent=a.agent, paths=[c.path for c in groups["hole"] + groups["free"]])
    for c in groups["free"]:
        print("%s: in the module %s, which no card holds, not committed" % (c.path, c.module))
        print('    extend your box with: p8 extend %s %s --agent %s --why "..."' % (a.card, c.module, a.agent))
    for c in groups["hole"]:
        print("%s: in no box, not committed" % c.path)
        print('    a hole in the schematic. Record it: p8 need .p8/schematic.json --agent %s --why "..."' % a.agent)
    if not a.leave_unowned:
        print("p8: nothing was committed. Take the module, or commit with --leave-unowned if your work does not need these files.")
        sys.exit(4)

def take_back(a: Args, new: str, before: str, v: Verdict, mine: list[str]) -> None:
    """Move the branch back to the commit before. Nothing is lost and nothing stays staged: the working files are as
    they were, and the files of the commit are open in the card's scratch space."""
    moved = git("update-ref", "-m", "p8 commit taken back", "HEAD", before, new, check=False).returncode == 0
    event("taken_back", agent=a.agent, card=a.card, commit=new[:7], why=v.failure)
    print(v.detail)
    print(v.failure)
    if moved:
        print("p8: the commit %s was taken back. Your files are as you left them. Fix them and commit again." % new[:7])
        returned(a.card, mine, before)
    else:
        print("p8: the commit %s could not be taken back because the branch moved. It is on the trunk and it is broken." % new[:7])
    sys.exit(5)

def commit_files(mine: list[str], msg: str, agent: str) -> None:
    # A file whose removal is already staged is in neither the folder nor the index, so git add cannot name it.
    # git commit can: it takes each path as the working folder has it, present or gone.
    present = [p for p in mine if os.path.lexists(os.path.join(ROOT, p)) or not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    if present:
        git("add", "--", *present)
    git("commit", "-q", "-m", msg, "--", *mine, env=identity(agent))

def cmd_commit(a: Args) -> None:
    """Commit the files the card put inside its box, and nothing else. A file changed in place and never put is named,
    and edit.in_place decides whether the commit takes it. It refuses while a changed file sits in no
    module, in a module nobody holds, or in a module of the box that another card took first, unless --leave-unowned
    is given. A file in no module, in a nested project or in a module the card does not solely hold is never committed. The
    commit is then checked from a clean copy of itself and taken back if that fails, unless verify.on_commit is false
    or --no-verify is given. A commit that changes a contract other modules use opens the card of the join that builds them."""
    sha, card = held_card(a.card, a.agent)
    t0 = time.time()
    lock = open(os.path.join(P8DIR, "commit.lock"), "w")
    fcntl.flock(lock, fcntl.LOCK_EX)  # held until the tool ends, so no commit lands on one that may be taken back
    waited = round(time.time() - t0, 3)
    groups = delta(a.agent)  # the one read of the folder this command makes: every changed file under its group
    refuse_unheld(a, groups)
    holes = {c.path for c in groups["hole"]}
    mine = solely_held(a, [p for p in changed_in(groups) if in_box(p, card) and p not in holes])
    if not mine:
        sys.exit("p8: nothing changed inside your box")
    mine = put_only(a.card, a.agent, mine)
    if verifying(a):
        refuse_cheaply(mine)  # the cheapest point: a commit that cannot stand is never made [PHIL-22]
    msg = a.message.strip() + "\n\nCard: %s\nAgent: %s" % (a.card, a.agent)
    if a.clauses:
        msg += "\nClauses: " + a.clauses
    before = tip("HEAD") or ZERO
    commit_files(mine, msg, a.agent)
    new = commit_at("HEAD")
    if verifying(a):
        v = verified(a.agent, new)
        if v.failure:
            take_back(a, new, before, v, mine)
    head = git("rev-parse", "--short", "HEAD").stdout.strip()
    event("commit", agent=a.agent, card=a.card, commit=head, files=len(mine), waited=waited)
    closed(a.card, mine)
    print("committed %s: %d files" % (head, len(mine)))
    open_join(a, mine)

def run_tests(target: str, where: str = ROOT) -> tuple[int, float, str]:
    """Run pytest on a target in the project, or in a copy of it: its status, the seconds it took and what it printed."""
    t0 = time.time()
    r = subprocess.run([sys.executable, "-B", "-m", "pytest", "-q", "-x", "-p", "no:cacheprovider", target], cwd=where, capture_output=True, text=True)
    return r.returncode, round(time.time() - t0, 2), (r.stdout + r.stderr)

def committed_tests(module: str) -> tuple[int, float, str]:
    """Run a module's contract tests on the committed work: in a spare checkout of the last commit, as p8 commit
    judges, so no unfinished file that lies in the shared folder takes part. A module with no tests of its own is
    judged by all of them."""
    work = tempfile.mkdtemp(prefix="p8-done-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, commit_at("HEAD"))
    try:
        where = os.path.join(work, PREFIX)
        return run_tests("tests/" + module if os.path.isdir(os.path.join(where, "tests", module)) else "tests", where)
    finally:
        git("worktree", "remove", "--force", work, check=False)

def cmd_test(a: Args) -> None:
    """Run the contract tests of one module and record the run."""
    rc, secs, out = run_tests("tests/" + a.module)
    event("test", agent=a.agent, module=a.module, rc=rc, secs=secs)
    print("\n".join(out.strip().splitlines()[-25:]))
    sys.exit(rc)

def cmd_done(a: Args) -> None:
    """Close a card. It closes only when a commit carries its Card line, unless the schematic marks the card no_commit
    with the reason, and when its contract tests ran and passed on the committed work, in a clean copy of the last
    commit. A skipped test does not count."""
    sha, card = held_card(a.card, a.agent)
    if owes_commit(a.card, card):
        sys.exit("p8: no commit carries 'Card: %s', so there is no work to close. Commit it with p8 commit. A card that needs no "
                 "commit says so in the schematic: \"no_commit\": \"<the reason>\". The card stays open." % a.card)
    rc, secs, out = committed_tests(card["module"])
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
