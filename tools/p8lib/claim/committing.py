"""The commit: the files a card put, made beside the trunk, verified, recorded on the board, and only then made the trunk."""
from __future__ import annotations

import os, re, sys, tempfile

from p8lib.gitio import Args, P8DIR, ZERO, git, identity, tip, tree_of
from p8lib.record import Card, event, held_card
from p8lib.clauses import in_order, reused
from p8lib.delivery.blame import red_before
from p8lib.delivery.finished import closed, put_only, returned
from p8lib.delivery.landing import trunk_still
from p8lib.delivery.stale import TRUNK
from p8lib.delivery.verifying import Verdict, verified
from p8lib.delivery.overlap import met
from p8lib.jurisdiction import Change, delta, in_box, schematic_at
from p8lib.settings import verify_mode
from p8lib.claim.cheaply import refuse_cheaply
from p8lib.claim.holding import solely_held
from p8lib.claim.joining import open_join
from p8lib.heliograph import beating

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
    if a.leave_unowned:  # the agent has said these are not its own, so it is not told how to take them
        print("left %d files for other cards. p8 who names where each falls." % len(groups["hole"] + groups["free"]))
        return
    for c in groups["free"]:
        print("%s: in the module %s, which no card holds, not committed" % (c.path, c.module))
        print('    extend your box with: p8 claim %s --module %s --agent %s --why "..."' % (a.card, c.module, a.agent))
    for c in groups["hole"]:
        print("%s: in no box, not committed" % c.path)
        print('    a hole in the schematic. Record it: p8 need .p8/schematic.json --agent %s --why "..."' % a.agent)
    print("p8: nothing was committed. Take the module, or commit with --leave-unowned if your work does not need these files.")
    sys.exit(4)

def refuse_failed(a: Args, new: str, before: str, v: Verdict, mine: list[str]) -> None:
    """Refuse a commit that failed from a clean copy of itself. It never reached the trunk, since the trunk moves only
    after a commit is verified and recorded, so nothing is moved back: the record says it was taken back, the working
    files are as they were, and the files of the commit are open in the card's scratch space."""
    event("taken_back", agent=a.agent, card=a.card, commit=new[:7], why=v.failure)
    print(v.detail)
    print(v.failure)
    red = red_before(before, v)
    if red:
        print("\n".join(red))
    print("p8: the commit %s was taken back before it reached the trunk. Your files are as you left them.%s" % (new[:7], "" if red else " Fix them and commit again."))
    returned(a.card, mine, before)
    sys.exit(5)

TRAILER = re.compile(r"[A-Za-z][A-Za-z0-9-]*: \S|\s+\S")  # a line of a trailer paragraph, or one that goes on from the line above

def spec(a: Args) -> str:
    """The message of the commit. Git takes every line up to the first blank one for the subject, so a message that
    goes straight on under its first line is given that blank line. The trailers p8 reads come last, in one paragraph
    with any the writer ended the message with, because Git reads the last paragraph alone."""
    subject, _, rest = a.message.strip().partition("\n")
    body = "\n\n" + rest.lstrip("\n") if rest.strip() else ""
    own = all(TRAILER.match(line) for line in re.split(r"\n\s*\n", body.strip())[-1].splitlines()) if body else False
    return "%s%s%sCard: %s\nAgent: %s%s" % (subject, body, "\n" if own else "\n\n", a.card, a.agent, "\nClauses: " + a.clauses if a.clauses else "")

def built(mine: list[str], msg: str, agent: str, before: str) -> str:
    """The commit of these files on top of before, made in an index of its own, so neither the trunk nor the shared
    index moves. Each path is taken as the folder has it, present or gone."""
    with tempfile.TemporaryDirectory(prefix="index-", dir=P8DIR) as own:  # two containers on one folder give out the same process ids
        env = dict(identity(agent), GIT_INDEX_FILE=os.path.join(own, "index"))
        git("read-tree", *([before] if before != ZERO else ["--empty"]), env=env)
        git("update-index", "--add", "--remove", "--", *mine, env=env)
        tree = git("write-tree", env=env).stdout.strip()
        return git("commit-tree", tree, *(["-p", before] if before != ZERO else []), "-m", msg, env=env).stdout.strip()

def refuse_reused(a: Args) -> None:
    """Refuse a message that gives a clause an id already spent, before anything is read of the folder or built. A
    later line with the same id replaces the text of the clause for every reader, and nobody is told."""
    found = reused(a.message, TRUNK)
    if found:
        sys.exit("%s\np8: nothing was committed, because a clause id is never reused. Your files are as you left them. Change the message and commit again." % "\n".join(found))

def given_back(a: Args, new: str, before: str, mine: list[str], why: str, said: str) -> None:
    """Stop a commit that was made and may not reach the trunk: the record says why, and its files are open again."""
    event("taken_back", agent=a.agent, card=a.card, commit=new[:7], why=why)
    returned(a.card, mine, before)
    sys.exit(said)

def moved_onto(a: Args, new: str, before: str, mine: list[str]) -> None:
    """Move the trunk onto a commit the record already names, and bring the shared index in step for its files. The
    trunk moves only from the tip the commit was made on, so a trunk that moved meanwhile takes nothing."""
    if git("update-ref", "-m", "p8 commit", "HEAD", new, before, check=False).returncode:
        given_back(a, new, before, mine, "the trunk moved while it was verified",
                   "p8: the trunk moved while %s was verified, so it was not moved onto it. Your files are as you left them. Commit again." % new[:7])
    git("reset", "-q", new, "--", *mine)

def cmd_commit(a: Args) -> None:
    """Commit the files the card put inside its box, and nothing else. A file changed in place and never put is named,
    and the commit refuses it. It refuses while a changed file sits in no
    module, in a module nobody holds, or in a module of the box that another card took first, unless --leave-unowned
    is given. A file in no module, in a nested project or in a module the card does not solely hold is never committed. The
    commit is made beside the trunk and checked from a clean copy of itself, unless --no-verify is given, with no lock held, so commits of different agents verify side by side. One that fails never
    reaches the trunk. One that passes is recorded on the board and only then becomes the trunk, with the trunk held
    still only to move it. A Clause line whose id an earlier commit introduced is refused before any of this, unless
    the message names that id in a Supersedes line. A commit that changes a contract other modules use opens the card of the join that builds
    them, once all of them are built."""
    _, card = held_card(a.card, a.agent)
    refuse_reused(a)  # the message alone settles it, so it costs one read of the history and no verification
    a.message = in_order(a.message)
    mine = taken(a, card)
    before = tip("HEAD") or ZERO
    new = built(mine, spec(a), a.agent, before)  # the trunk does not move until the record names what moves it
    with beating(a.agent, a.card, "verifying a commit"):  # a verification takes minutes, and the holder is not quiet
        landed_on(a, card, mine, before, new)
    open_join(a, mine)

def landed_on(a: Args, card: Card, mine: list[str], before: str, new: str) -> None:
    """Verify the commit with no lock held, then hold the trunk still only to move it, verifying again when what
    landed meanwhile meets it."""
    said = ""
    while True:
        if a.verify:
            v = verified(a.agent, new, a.card)
            if v.failure:
                refuse_failed(a, new, before, v, mine)
            said = v.summary
        with trunk_still("%s on the card %s" % (a.agent, a.card), "commit") as waited:  # held only to move the trunk
            now = tip("HEAD") or ZERO
            moved, again = rebased(a, mine, before, new, now, said) if now != before else (new, False)
            if not again:
                landed(a, moved, now, mine, waited)
                break
        before, new = now, moved

def taken(a: Args, card: Card) -> list[str]:
    """The files this commit takes, read off one look at the folder, after the cheapest checks they must pass."""
    groups = delta(a.agent)  # the one read of the folder this command makes: every changed file under its group
    refuse_unheld(a, groups)
    holes = {c.path for c in groups["hole"]}
    mine = solely_held(a, [p for p in changed_in(groups) if in_box(p, card) and p not in holes])
    if not mine:
        sys.exit("p8: nothing changed inside your box")
    mine = put_only(a.card, a.agent, mine)
    if a.verify:
        refuse_cheaply(mine)  # the cheapest point: a commit that cannot stand is never made [PHIL-22]
    return mine

def rebased(a: Args, mine: list[str], before: str, new: str, now: str, said: str) -> tuple[str, bool]:
    """The trunk moved while the commit was verified: the commit made again on the new tip, and whether it must be
    verified again because what landed meets it. When it does not, the first verification stands, recorded for the
    new commit before the trunk moves, with what that verification said, so p8 done takes it as it would the first."""
    found = reused(a.message, TRUNK)  # what landed meanwhile may have introduced the same id
    if found:
        given_back(a, new, now, mine, "a clause id was introduced on the trunk while it was verified",
                   "%s\np8: that landed while %s was verified, so %s was not moved onto the trunk. Your files are as you left them. Change the message and commit again." % ("\n".join(found), new[:7], new[:7]))
    moved = built(mine, spec(a), a.agent, now)
    where = met(before, new, now, schematic_at(now) or {}) if a.verify else []
    if where:
        print("p8: the trunk moved while %s was verified, and what landed meets it (%s). Verifying it again on the new tip." % (new[:7], "; ".join(where)), flush=True)
        return moved, True
    if a.verify:
        event("verified", agent=a.agent, card=a.card, commit=moved[:8], tree=tree_of(moved), secs=0.0, mode=verify_mode(),
              summary="verified as %s on %s, and what landed meanwhile meets none of it: %s" % (new[:8], before[:8], said))
    return moved, False

def landed(a: Args, new: str, before: str, mine: list[str], waited: float) -> None:
    """Record the commit and only then move the trunk onto it, with the trunk held still."""
    short = git("rev-parse", "--short", new).stdout.strip()
    event("commit", agent=a.agent, card=a.card, commit=short, files=len(mine), waited=waited)
    moved_onto(a, new, before, mine)
    closed(a.card, a.agent, mine)
    print("committed %s: %d files" % (short, len(mine)))
