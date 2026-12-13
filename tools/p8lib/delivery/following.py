"""Following: the other way finished files arrive. The trunk's files land in the shared folder in one step."""
from __future__ import annotations

import os, subprocess, sys

from p8lib.gitio import Args, PREFIX, TOP, commit_at, git, identity_of, is_ancestor, new_tree
from p8lib.record import event
from p8lib.sync import has_origin
from p8lib.delivery.derived import derived, rebuilt
from p8lib.delivery.drawing import PATH, cards_kept
from p8lib.delivery.landing import Arrival, hashes, land, landing, trunk_still
from p8lib.delivery.replays import recorded, vouched
from p8lib.delivery.scratch import SCRATCH, cards, ledger
from p8lib.delivery.tidying import tidied

def waiting(mine: str, theirs: str) -> list[str]:
    """The local commits whose change main on origin does not hold yet, oldest first. A rebase lands a commit as a
    new one, so a change is matched by what it does to the files, never by its hash."""
    return [l[2:] for l in git("cherry", theirs, mine).stdout.splitlines() if l.startswith("+")]

def replayed_on(onto: str, later: list[str]) -> list[str]:
    """Each waiting commit made again on top of the trunk, in Git alone, with no working file touched, in order. Where
    one and the trunk changed the same lines, two finished files disagree: nothing moves and the files are named.
    Cards that both drew in the schematic are no disagreement, and all of them are kept. A derived file the commit
    changed is no disagreement either: it is rebuilt by its command from the replayed tree."""
    new, made = onto, []
    for c in later:
        r = git("merge-tree", "--write-tree", "--name-only", "--merge-base", c + "^", new, c, check=False)
        out = r.stdout.split("\n\n")[0].splitlines()
        rebuild = derived(git("diff-tree", "-r", "--name-only", "--no-commit-id", c + "^", c).stdout.split())
        clash = set(out[1:]) - set(rebuild)  # a derived file never disagrees: it is rebuilt from its sources
        both = cards_kept(c, new) if r.returncode and clash == {PREFIX + PATH} else None
        if both:
            out = [new_tree(out[0], {PREFIX + PATH: both})]
        if r.returncode and clash and not both:
            sys.exit("p8: nothing was moved. The local commit %s and main on origin both changed %s. Two finished files "
                     "disagree, so a contract is missing a line. Fix it there, then follow." % (c[:8], ", ".join(out[1:]) or "the same file"))
        out = [rebuilt(out[0], rebuild)] if rebuild else out
        msg = git("log", "-1", "--format=%B", c).stdout
        new = git("commit-tree", out[0], "-p", new, "-m", msg, env=identity_of(c)).stdout.strip()
        made.append(new)
    return made

Change = tuple[str, int, str | None, str | None]  # a path from the top of the repository, its new mode, and the blobs before and after

def arriving(mine: str, new: str) -> list[Change]:
    """Every file that differs between what the workspace holds and what it will hold."""
    parts = git("diff-tree", "-r", "-z", "--no-renames", mine, new).stdout.split("\0")
    out: list[Change] = []
    for meta, path in zip(parts[0::2], parts[1::2]):
        _, mode, old, blob, _ = meta.lstrip(":").split()
        if "160000" not in meta:  # a submodule is another repository's business
            out.append((path, int(mode, 8), None if set(old) == {"0"} else old, None if set(blob) == {"0"} else blob))
    return out

def opened() -> dict[str, tuple[str, str | None]]:
    """Every file a card in someone's hands has open, from the top of the repository, with the card and its holder.
    A lease belongs to a holder and ends with the holding: a card that is done, parked or waiting on the board with
    nobody on it holds nothing, so the copies it left in its scratch space never stop the trunk arriving."""
    names = [f[:-5] for f in (os.listdir(SCRATCH) if os.path.isdir(SCRATCH) else []) if f.endswith(".json")]
    live = {cid: c.get("owner") for cid, c in cards().items() if c.get("status") == "doing"}
    return {PREFIX + p: (card, live[card]) for card in names if card in live for p in ledger(card)}

def in_the_way(found: list[Change]) -> list[str]:
    """One line for each arriving file that may not be written: a card has it open, or the shared folder holds a
    version that no commit has. A follow never writes over either."""
    held, now = opened(), hashes([c[0] for c in found], TOP, filters=True)
    out: list[str] = []
    for path, _, old, blob in found:
        if path in held:
            card, holder = held[path]
            out.append("%s: %s has it open on card %s" % (path, holder or "an agent", card))
        elif now[path] not in (old, blob):
            out.append("%s: the shared folder holds a version that is not committed" % path)
    return out

def content(blob: str) -> bytes:
    """What a blob holds."""
    return subprocess.run(["git", "cat-file", "blob", blob], cwd=TOP, capture_output=True, check=True).stdout

def follow_main(mine: str, theirs: str) -> None:
    """Put the local commits origin does not have on top of main on origin, and put every file that changes into
    the shared folder in one step, all or nothing. The index follows, so nothing is left staged."""
    later = waiting(mine, theirs)
    made = replayed_on(theirs, later)
    new = made[-1] if made else theirs
    if made:
        vouched(later, made, git("merge-base", mine, theirs).stdout.strip(), mine, theirs)  # the trunk moves only to verified content
    found = arriving(mine, new)
    with landing():
        bad = in_the_way(found)
        if bad:
            print("\n".join(bad))
            sys.exit("p8: nothing was moved. Commit or put what is in hand, then follow. The trunk's files arrive all together or "
                     "not at all. A card whose agent has stopped is handed back with p8 hand-back, which gives up what it held.")
        land([Arrival(path, content(blob) if blob else None, mode) for path, mode, _, blob in found], TOP)
        git("update-ref", "-m", "p8 follow", "HEAD", new, mine)
        if found:
            git("reset", "-q", "--pathspec-from-file=-", "--pathspec-file-nul", inp="\0".join(":(top,literal)" + c[0] for c in found))
    recorded(later, made)
    event("follow", onto=theirs[:8], replayed=len(later), files=len(found))
    print("main now sits on origin (%s) with %d local commits replayed on top. %d files arrived in the shared folder in one step."
          % (theirs[:8], len(later), len(found)))

def unlanded(ref: str) -> list[str]:
    """The commits of a branch that change a file and whose change main on origin does not hold."""
    extra = [l[2:] for l in git("cherry", "refs/remotes/origin/main", ref).stdout.splitlines() if l.startswith("+")]
    return [c for c in extra if git("diff-tree", "-r", "--root", "--no-commit-id", "--name-only", c).stdout.strip()]

def say_landed() -> None:
    """Name the pr/* branches on origin that main on origin now holds in full."""
    git("fetch", "-q", "--prune", "origin", "+refs/heads/pr/*:refs/remotes/origin/pr/*", check=False)
    refs = git("for-each-ref", "--format=%(refname)", "refs/remotes/origin/pr/").stdout.split()
    landed = [r[len("refs/remotes/origin/"):] for r in refs if not unlanded(r)]
    if landed:
        print("fully in main on origin: %s. p8 does not delete a branch on origin. A person may." % ", ".join(landed))

def cmd_follow(a: Args) -> None:
    """Bring the workspace in step with main on origin, on any machine. Local commits that origin does not have yet
    are replayed on top, and every file the trunk changed is put into the shared folder in one step, all or nothing.
    It waits for a commit that is being verified, so the commit that was verified is the one that stays.
    It never writes a file some card has open or one with uncommitted work. It first gives up the view checkout and
    the scratch space of every card that has ended, because being in step is also holding nothing that ended. It
    ends by naming the pr/* branches on origin that main now holds in full."""
    tidied()  # before anything that can stop the follow: what ended is given up whether or not the trunk has moved
    if not has_origin():
        sys.exit("p8: no origin to follow")
    git("fetch", "-q", "origin", "+refs/heads/main:refs/remotes/origin/main")
    with trunk_still("the coordinator", "follow"):  # HEAD is read inside, so it is never a commit that is taken back meanwhile
        mine, theirs = commit_at("HEAD"), commit_at("refs/remotes/origin/main")
        if mine == theirs or is_ancestor(theirs, mine):
            print("main already holds everything on origin")
        else:
            follow_main(mine, theirs)
    say_landed()
