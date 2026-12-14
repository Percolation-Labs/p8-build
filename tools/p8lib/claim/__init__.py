"""What an agent does with a card: claim it, grow it, commit inside it, close it."""
from __future__ import annotations

import os, sys, time

from p8lib.gitio import Args, ROOT, git, schematic
from p8lib.record import Card, all_cards, event, held_card, held_now, read_card, refuse_done, write_card
from p8lib.sync import delivered, sync
from p8lib.delivery.scratch import release
from p8lib.delivery.ground import ground
from p8lib.jurisdiction import GROUPS, box_leaks, box_of, declares_jurisdiction, delta, module_of_path, nested_in, owner_of
from p8lib.claim.asking import ask, core, held_words, who
from p8lib.claim.committing import cmd_commit as cmd_commit
from p8lib.claim.flags import place
from p8lib.claim.founding import card_lines, drawn, refuse_unfounded
from p8lib.claim.parking import handed_back_line
from p8lib.claim.recording import refuse_unverified
from p8lib.claim.proving import committed_tests, run_tests, say_untested, tests_of, verified_already
from p8lib.claim.holding import fault_lines, owes_commit, take

def no_core(what: str) -> None:
    """Stop where no p8b that knows every ask came with the tool: the lease is the core's one decision, and a tool that
    judged modules on its own would answer otherwise than p8 open does."""
    sys.exit("p8: no p8b that knows this tool's asks came with it, so no lease can be decided and nothing was %s. "
             "Build it beside the tool with: dune build --root core" % what)

def occupied(a: Args, holder: str | None) -> None:
    """Record that a card was found in other hands, say so and end with status 3."""
    event("occupied", agent=a.agent, card=a.card, holder=holder)
    print("occupied by %s. Delegate to them or take other work." % holder)
    sys.exit(3)

def cmd_claim(a: Args) -> None:
    """Take a card, and with it every module in its surface. The first claim to reach the board holds it and any other
    is told who does. It is refused when the card is done, while a card in play holds one of its modules, since a module has one holder at a
    time, and while the founding is not accepted and the card is drawn after it. The claim prints what the card says: what to do, its rule and what closes it."""
    refuse_unfounded(a.card, schematic())
    p8b = core()
    if p8b:
        claim_through(p8b, a)
        return
    sync()
    for _ in range(20):
        sha, c = read_card(a.card)
        if c is None:
            sys.exit("p8: no such card " + a.card)
        refuse_done(a.card, a.agent, c)
        if c.get("owner") and c["owner"] != a.agent:
            occupied(a, c["owner"])
        if c.get("contract"):
            no_core("claimed")  # only the core decides a contract lease
        if c.pop("waits_on", None):
            c["resumed"] = time.time()  # a card that waited is in hand from now, not from its first claim
        c["owner"], c["status"] = a.agent, "doing"
        if take(a, c, sha, "claim", c.get("surface", [])):
            sync()  # if another device claimed it first, my claim is dropped here
            holder = (read_card(a.card)[1] or {}).get("owner")
            if holder != a.agent:
                occupied(a, holder)
            your_box(a, "claimed %s" % a.card)
            return
        time.sleep(0.05)
    sys.exit("p8: could not claim, the card kept changing")

def your_box(a: Args, said: str = "") -> None:
    """What a claim tells its agent once it is granted: the box, the fault lines on it, and what the card says. The
    core says the verdict itself, so after it the box follows alone."""
    c = read_card(a.card)[1] or {}
    print("%s. Your box:" % said if said else "Your box:")
    print("\n".join(["  " + pat for pat in box_of(c) + fault_lines(all_cards(), a.card)]
                    + handed_back_line(c) + card_lines(drawn(a.card, schematic()) or c)))

def claim_through(p8b: str, a: Args) -> None:
    """A claim whose lease decision and board write are the core's. The tool keeps its own checks before it and
    the box after it."""
    c = read_card(a.card)[1]
    if c is not None:  # a card this clone has not seen yet is the core's to find, after it syncs
        refuse_done(a.card, a.agent, c)
    ask(p8b, a, ["claim", a.card])
    your_box(a)

def extend_through(p8b: str, a: Args) -> None:
    """An extension whose lease decision and board write are the core's, with the box it leaves after it."""
    ask(p8b, a, ["extend", a.card, a.module, "--why", a.why])
    print("Your box:")
    print("\n".join("  " + line for line in box_of(read_card(a.card)[1] or {})))

def cmd_extend(a: Args) -> None:
    """Grow the surface of a card you hold by one module. It takes a module, never a path. It is granted at once
    when no other card in someone's hands has that module, and refused while one holds it on a lease that still runs,
    with who holds it. It asks through the same decision as a claim, so a holder quiet past flow.quiet_minutes gives
    the module up at once; where the core came with the tool, the core decides and writes. Either way it is recorded:
    an extension is a boundary that was drawn too small."""
    sha, card = held_card(a.card, a.agent)
    if "surface" not in card:
        sys.exit("p8: card %s has no surface. Its schematic still uses pattern boxes, and a box grows by module only." % a.card)
    if a.module not in [m["id"] for m in schematic()["modules"]]:
        sys.exit("p8: no module %s in the schematic. p8 extend takes a module, never a path. A file that belongs to no module is a hole "
                 "in the schematic: record it with p8 need .p8/schematic.json --agent %s --why \"...\"" % (a.module, a.agent))
    p8b = core()
    if p8b:
        extend_through(p8b, a)
        return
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
    """Where each path falls: its module, the card in someone's hands that works in it, and who holds the file, as the
    one lease decision would answer an open of it."""
    answers, cards = who(a.paths), all_cards()
    for path in a.paths:
        print(falls(path, cards, answers.get(path)))

def falls(path: str, cards: dict[str, Card], answer: dict[str, object] | None) -> str:
    """Where one path falls, in one line."""
    if os.path.isdir(os.path.join(ROOT, path)) and nested_in(path) is None and declares_jurisdiction(schematic()):
        return folder_falls(path)
    cid, owner = owner_of(path, cards)
    works = "where card %s (%s) works" % (cid, owner) if cid else "where no card in hand works"
    if nested_in(path):
        return "%s: inside the nested project %s. Its own modules and cards hold it, and no card of this project can. Run p8 from that folder." % (path, nested_in(path))
    if not declares_jurisdiction(schematic()):
        return "%s is in the box of card %s, held by %s" % (path, cid, owner) if cid else "%s is in no box. It belongs to the design stage." % path
    if module_of_path(path) is None:
        return "%s: a hole in the schematic. It belongs to no module, so nobody can commit it. Record it with p8 need .p8/schematic.json" % path
    return "%s: module %s, %s" % (path, module_of_path(path), "%s, %s" % (works, held_words(answer)) if answer else works)

def folder_falls(path: str) -> str:
    """The modules a folder has files of, and those with a home in it that hold no file yet. A folder itself is nobody's."""
    files = git("ls-files", "--", path).stdout.splitlines()
    top = os.path.normpath(path)
    homed = {str(m["id"]) for m in schematic()["modules"] for h in m.get("homes", []) if (h + "/").startswith(top + "/")}
    found = sorted({m for m in map(module_of_path, files) if m} | homed)
    if not found:
        return "%s: a folder with no file of any module" % path
    return "%s: a folder with files of the module%s %s. Ask for a file to see who holds it." % (path, "s" if len(found) > 1 else "", ", ".join(found))

def cmd_need(a: Args) -> None:
    """Record that the work needs something outside the box. The file is not edited."""
    cid, owner = owner_of(a.path, all_cards())
    event("need", agent=a.agent, path=a.path, why=a.why, card=cid, holder=owner)
    delivered()  # said done only once origin holds it
    where = place(a.path, all_cards(), ground(fresh=False).nested)  # the folder as the event's own state read it, its leases from the board's cards
    print("logged. %s is %s. Do not edit it. Work around it or stop and report." % (a.path, where))
    mine, module = held_now(a.agent), module_of_path(a.path)
    if mine and module and cid is None:
        print('Or take it into your own card, since nobody holds it: p8 extend %s %s --agent %s --why "..."' % (mine, module, a.agent))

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

def cmd_test(a: Args) -> None:
    """Run the tests of one module where the schematic says they are, as p8 done does, and record the run."""
    rc, secs, out = run_tests(tests_of(a.module, lambda home: os.path.isdir(os.path.join(ROOT, home))))
    event("test", agent=a.agent, module=a.module, rc=rc, secs=secs)
    print("\n".join(out.strip().splitlines()[-25:]))
    sys.exit(rc)

def cmd_done(a: Args) -> None:
    """Close a card. It closes only when a commit carries its Card line, unless the schematic marks the card no_commit
    with the reason, when the record holds a verification of the card made at or after its last commit on the trunk,
    and when its contract tests ran and passed on the committed work, in a clean copy of the last commit. A skipped
    test does not count. What p8 commit has verified on that very tree is not run again."""
    sha, card = held_card(a.card, a.agent)
    if owes_commit(a.card, card):
        sys.exit("p8: no commit carries 'Card: %s', so there is no work to close. Commit it with p8 commit. A card that needs no "
                 "commit says so in the schematic: \"no_commit\": \"<the reason>\". The card stays open." % a.card)
    refuse_unverified(a.card, a.agent)
    known = verified_already(card["module"])
    rc, secs, out = (0, 0.0, known) if known else committed_tests(card["module"])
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
    gone = release(a.card)
    delivered()
    print("card %s done" % a.card)
    say_untested(a.card)
    if gone:
        print("gave up %d open file(s): %s. The trunk holds what their copies held, all but any named above as kept."
              % (len(gone), ", ".join(gone)))

def cmd_audit(a: Args) -> None:
    """Every file an agent committed outside the box of the card its commit names."""
    total, leaks = box_leaks()
    for sha, author, path in leaks:
        print("LEAK %s %s touched %s" % (sha, author, path))
    print("%d files committed by agents, %d outside their box" % (total, len(leaks)))

def cmd_decide(a: Args) -> None:
    """An agent records a choice it made on its own, so the supervisor can review it at the retro."""
    event("decision", agent=a.agent, what=a.what, why=a.why)
    delivered()
    print("recorded. Carry on.")
