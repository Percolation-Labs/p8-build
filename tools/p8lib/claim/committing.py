"""The commit: the files a card put, made into one commit, verified, and taken back when they do not pass."""
from __future__ import annotations

import os, sys

from p8lib.gitio import Args, ROOT, ZERO, commit_at, git, identity, tip
from p8lib.record import Card, event, held_card
from p8lib.delivery.blame import red_before
from p8lib.delivery.finished import closed, put_only, returned
from p8lib.delivery.landing import trunk_still
from p8lib.delivery.verifying import Verdict, verified
from p8lib.jurisdiction import Change, delta, in_box
from p8lib.claim.cheaply import refuse_cheaply, verifying
from p8lib.claim.holding import solely_held
from p8lib.claim.joining import open_join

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
        print("left %d files for other cards. p8 delta names them." % len(groups["hole"] + groups["free"]))
        return
    for c in groups["free"]:
        print("%s: in the module %s, which no card holds, not committed" % (c.path, c.module))
        print('    extend your box with: p8 extend %s %s --agent %s --why "..."' % (a.card, c.module, a.agent))
    for c in groups["hole"]:
        print("%s: in no box, not committed" % c.path)
        print('    a hole in the schematic. Record it: p8 need .p8/schematic.json --agent %s --why "..."' % a.agent)
    print("p8: nothing was committed. Take the module, or commit with --leave-unowned if your work does not need these files.")
    sys.exit(4)

def take_back(a: Args, new: str, before: str, v: Verdict, mine: list[str]) -> None:
    """Move the branch back to the commit before. Nothing is lost and nothing stays staged: the working files are as
    they were, and the files of the commit are open in the card's scratch space."""
    moved = git("update-ref", "-m", "p8 commit taken back", "HEAD", before, new, check=False).returncode == 0
    event("taken_back", agent=a.agent, card=a.card, commit=new[:7], why=v.failure)
    print(v.detail)
    print(v.failure)
    red = red_before(before, v)
    if red:
        print("\n".join(red))
    if moved:
        print("p8: the commit %s was taken back. Your files are as you left them.%s" % (new[:7], "" if red else " Fix them and commit again."))
        returned(a.card, mine, before)
    else:
        print("p8: the commit %s could not be taken back because the branch moved. It is on the trunk and it is broken." % new[:7])
    sys.exit(5)

def spec(a: Args) -> str:
    """The message of the commit. Git takes every line up to the first blank one for the subject, so a message that
    goes straight on under its first line is given that blank line. The trailers p8 reads come last."""
    subject, _, rest = a.message.strip().partition("\n")
    body = "\n\n" + rest.lstrip("\n") if rest.strip() else ""
    return "%s%s\n\nCard: %s\nAgent: %s%s" % (subject, body, a.card, a.agent, "\nClauses: " + a.clauses if a.clauses else "")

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
    or --no-verify is given. A commit that changes a contract other modules use opens the card of the join that builds them, once all of them are built."""
    _, card = held_card(a.card, a.agent)
    with trunk_still("%s on the card %s" % (a.agent, a.card), "commit") as waited:  # so nothing lands on a commit that may be taken back
        commit_put(a, card, waited)

def commit_put(a: Args, card: Card, waited: float) -> None:
    """Make the commit, verify it and close its files, with the trunk held still."""
    groups = delta(a.agent)  # the one read of the folder this command makes: every changed file under its group
    refuse_unheld(a, groups)
    holes = {c.path for c in groups["hole"]}
    mine = solely_held(a, [p for p in changed_in(groups) if in_box(p, card) and p not in holes])
    if not mine:
        sys.exit("p8: nothing changed inside your box")
    mine = put_only(a.card, a.agent, mine)
    if verifying(a):
        refuse_cheaply(mine)  # the cheapest point: a commit that cannot stand is never made [PHIL-22]
    before = tip("HEAD") or ZERO
    commit_files(mine, spec(a), a.agent)
    new = commit_at("HEAD")
    if verifying(a):
        v = verified(a.agent, new, a.card)
        if v.failure:
            take_back(a, new, before, v, mine)
    head = git("rev-parse", "--short", "HEAD").stdout.strip()
    event("commit", agent=a.agent, card=a.card, commit=head, files=len(mine), waited=waited)
    closed(a.card, a.agent, mine)
    print("committed %s: %d files" % (head, len(mine)))
    open_join(a, mine)
