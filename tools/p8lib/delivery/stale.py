"""An open never starts from a stale base: before it copies, the clone takes in what the trunk on origin changed."""
from __future__ import annotations

from p8lib.gitio import Args, commit_at, git, is_ancestor
from p8lib.sync import has_origin

TRUNK = "refs/remotes/origin/main"

def moved_on_origin(paths: list[str]) -> list[str]:
    """The paths the trunk on origin changed since this clone's trunk last met it, fetched once. None of them when
    there is no origin, or when this clone's trunk already holds everything origin's does."""
    if not paths or not has_origin():
        return []
    git("fetch", "-q", "origin", "+refs/heads/main:" + TRUNK, check=False)
    theirs = git("rev-parse", "-q", "--verify", TRUNK + "^{commit}", check=False).stdout.strip()
    if not theirs:
        return []
    mine = commit_at("HEAD")
    if mine == theirs or is_ancestor(theirs, mine):
        return []
    base = git("merge-base", mine, theirs).stdout.strip()
    return git("diff", "--name-only", base, theirs, "--", *paths).stdout.split()

def from_the_trunk(a: Args, paths: list[str], granted: list[str]) -> None:
    """Bring this clone in step with the trunk on origin before an open copies, when the trunk changed a path being
    opened: a file another clone landed and then gave back is edited from what it landed, never from the copy this
    clone had. Asked after the lease, since a holder gives a file back only once its change is on the trunk. When the
    follow cannot move, the leases this open was just granted go back and the open ends with the follow's reason."""
    moved = moved_on_origin(paths)
    if not moved:
        return
    print("the trunk on origin changed %s since this clone last followed it, so the open follows it first." % ", ".join(moved))
    from p8lib.delivery.following import cmd_follow  # asked here: following imports the scratch space, which calls this
    try:
        cmd_follow(Args(agent=a.agent))
    except SystemExit:
        from p8lib.claim.asking import release
        release(a, granted, "the open could not follow the trunk first")
        print("p8: nothing was opened, and its leases went back: the files would have been copied from a stale base.")
        raise
