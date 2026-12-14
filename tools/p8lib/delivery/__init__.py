"""Delivery: verify locally, deliver as a pull request written as an ADR, trace a break. Its other parts are
landing, scratch, view, finished, following, tidying, cheap, verifying, blame and tracing."""
from __future__ import annotations

import os, re, sys

from p8lib.gitio import Args, ENTRY, GUARD, HOOK, commit_at, git, identity_of, tree_of
from p8lib.record import event, events
from p8lib.settings import setting, verify_mode
from p8lib.sync import has_origin, sync
from p8lib.jurisdiction import changed_paths
from p8lib.delivery.cheap import TOOL_FIRST, cheap_findings
from p8lib.delivery.release import smoked
from p8lib.delivery.staging import staged
from p8lib.delivery.tracing import trace
from p8lib.delivery.verifying import judge as judge, verified  # judge is called by name in the tool of the commit that is judged

def cmd_guard(a: Args) -> None:
    """Install the hook that refuses a push to main while pull requests are required, with gitio's text where Git
    looks for it, so gitio knows the hook as its own and leaves it out of the pushes of the tool's own channels."""
    os.makedirs(os.path.dirname(HOOK), exist_ok=True)
    with open(HOOK, "w") as f:
        f.write(GUARD % ENTRY)
    os.chmod(HOOK, 0o755)
    print("guard installed: a push to main is refused while delivery.pull_requests is true")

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

def decided(commit: str, title: str, body: str) -> str:
    """The commit a pull request delivers: the verified commit with the decision in its message, as a block that
    starts "Decision:". It is a commit beside main with the same tree and parents, so what was verified is what is
    delivered, and main in the workspace is not rewritten under the agents committing on it. p8 follow takes the
    landed copy in. A commit of its own with no file changed was tried first and the host dropped it on a rebase merge."""
    msg = git("log", "-1", "--format=%B", commit).stdout.rstrip("\n")
    if "\nDecision: " in msg:
        return commit
    parents = [x for p in git("log", "-1", "--format=%P", commit).stdout.split() for x in ("-p", p)]
    message = with_decision(msg, "Decision: %s\n\n%s" % (title, body.strip()))
    return git("commit-tree", tree_of(commit), *parents, "-m", message, env=identity_of(commit)).stdout.strip()

def next_step(origin: str, branch: str) -> str:
    """What lands a pushed branch: the page that opens the pull request on GitHub, whose address for it is known, or
    the plain Git steps that land it on any other origin. They need a checkout of their own, since agents work here."""
    at = re.fullmatch(r"(?:https://(?:[^/@]+@)?|ssh://git@|git@)github\.com[:/](.+?)(?:\.git)?/?", origin)
    if at:
        return "open: https://github.com/%s/compare/main...%s?expand=1" % (at[1], branch)
    return ("This origin has no page p8 knows for a pull request. Open one there if it has them, or land the branch with Git, in "
            "another clone and never in this folder:\n    git fetch origin\n    git checkout -B landing origin/%s\n"
            "    git rebase origin/main\n    git push origin HEAD:main\nThen p8 follow here." % branch)

def deliver_branch(branch: str, commit: str) -> None:
    """Push one commit to origin as a branch, or make the branch locally when there is no origin."""
    if has_origin():
        git("push", "-q", "origin", "%s:refs/heads/%s" % (commit, branch))
        print("pushed %s" % branch)
        print(next_step(git("remote", "get-url", "origin").stdout.strip(), branch))
    else:
        git("update-ref", "refs/heads/" + branch, commit)
        print("no origin, so the branch %s was made locally" % branch)

def newest_verified() -> tuple[str, int]:
    """The newest commit on main that passed verification, and how many commits main has gained since. Other agents
    commit while one verifies, so the trunk is delivered up to what was verified and never waits for a quiet moment."""
    trees = {e.get("tree") for e in events() if e["kind"] == "verified"}
    rows = git("log", "--first-parent", "-n", "1000", "--format=%H %T", "HEAD").stdout.split("\n")
    for later, row in enumerate(r for r in rows if r):
        if row.split()[1] in trees:
            return row.split()[0], later
    sys.exit("p8: this work has not been verified: no commit on main has passed p8 verify. Run p8 verify first. The trunk build is not there to catch what you could have caught.")

def cmd_pr(a: Args) -> None:
    """Deliver the newest verified commit on main as a pull request branch, with everything before it. The description
    is written in ADR language and is checked here. It is not kept as a file in the repository: the pull request is
    where a decision is recorded. Commits made after the verified one wait for the next round, and p8 follow keeps
    them on top once the branch has landed. The name is bare: a leading pr/ is refused before any work. The title starts
    with 'ADR: ', and the description is read from a file."""
    if a.name.startswith("pr/"):
        sys.exit("p8: pass a bare pull request name without the 'pr/' prefix; p8 adds it. Nothing was delivered.")
    if not a.title.startswith("ADR: "):
        sys.exit("p8: a pull request title starts with 'ADR: ' and states the decision")
    if not os.path.isfile(a.body):
        sys.exit("p8: --body takes the file that holds the description, and there is no file %.80s. Nothing was delivered." % a.body.split("\n")[0])
    with open(a.body) as f:
        body = f.read()
    gaps = adr_gaps(body)
    if gaps:
        sys.exit("p8: the description needs text under each of: %s. Missing or empty: %s" % (", ".join(ADR_SECTIONS), ", ".join(gaps)))
    commit, later = newest_verified()
    if git("branch", "-r", "--contains", commit).stdout.strip():  # asked first: a landed commit carries a decision already
        sys.exit("p8: this work has not been verified. The newest verified commit, %s, is already on origin and the %d commits "
                 "made since have not passed p8 verify, so there is nothing to deliver. Run p8 verify first." % (commit[:8], later))
    on_tip_for_workflows(commit)  # asked before any test runs: GitHub cannot rebase a workflow change
    owed(a.agent or "p8", commit)  # pr takes no --agent: its delivery is verified as p8, as p8 verify is by default
    staged(commit)  # a repository that holds the core delivers only what p8b's gating stages pass
    smoked(commit)  # a repository that ships a release delivers only what installs, claims and says as a user's does
    branch = "pr/" + a.name
    deliver_branch(branch, decided(commit, a.title[5:], body))
    if later:
        print("delivered up to %s, the newest verified commit. %d later commits wait for the next round: p8 verify, then p8 pr." % (commit[:8], later))
    event("pr", name=a.name, title=a.title, branch=branch, commit=commit[:8], waiting=later)
    sync()

WORKFLOWS = ".github/workflows/"  # a change here lands only from the tip of main: the runner's token may not rebase it

def on_tip_for_workflows(commit: str) -> None:
    """Refuse a delivery that changes a workflow and does not sit on the tip of origin's main, naming the files,
    because the host will not let the runner's token rebase a workflow change and it would stop at the merge."""
    if not has_origin():
        return
    git("fetch", "-q", "origin", "main", check=False)
    main = git("rev-parse", "-q", "--verify", "refs/remotes/origin/main", check=False).stdout.strip()
    if not main or not git("merge-base", "--is-ancestor", main, commit, check=False).returncode:
        return
    base = git("merge-base", main, commit, check=False).stdout.strip()
    flows = [f for f in git("diff", "--name-only", base, commit).stdout.split() if f.startswith(WORKFLOWS)] if base else []
    if flows:
        sys.exit("p8: this delivery changes %s and does not sit on the tip of origin's main, and the host will not let its "
                 "runner rebase a workflow change. Run p8 follow, then p8 verify and p8 pr again. Nothing was delivered." % ", ".join(flows))

def owed(agent: str, commit: str) -> None:
    """Run what a delivery owes before it leaves: under verify.mode strict the commit already passed everything, and
    otherwise the tests of what the delivered commits touched and of the modules that use them, less what passed on
    the same content. A failure delivers nothing."""
    if verify_mode() == "strict":
        return
    v = verified(agent, commit, tier="delivery")
    if v.failure:
        print(v.detail)
        sys.exit(v.failure + ". Nothing was delivered.")
    print("delivery verified in %.2fs of processor time: %s" % (v.secs, v.summary))

def cmd_find_break(a: Args) -> None:
    """The local, Python-only tracer: which commit broke the tests. Git bisect does the search in a spare worktree,
    so the shared directory is untouched. It names a commit only when it tested that commit and the one before it,
    and says what it could not test instead. The central build does not use this. It traces a break with p8b trunk."""
    trace(a.good, a.tests)

def cmd_verify(a: Args) -> None:
    """What a contributor owes before delivering: the schematic check and every command of verify.commands, on their
    own machine, inside the time budget. It tests the committed work in a spare checkout, never the working directory,
    so what is verified is exactly what will be delivered. Nothing here runs on a pull request or a branch."""
    head = commit_at("HEAD")
    found = cheap_findings(head)  # the cheapest point of this command: nothing is built over a cap or a boundary
    if found:
        print("\n".join(found))
        sys.exit(TOOL_FIRST)
    v = verified(a.agent, head, tier="delivery")
    if v.failure:
        print(v.detail)
        sys.exit(v.failure)
    left = [p for p in changed_paths() if not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    print("verified in %.2fs of processor time (budget %ds): %s" % (v.secs, setting("testing.local_budget_secs"), v.summary))
    if left:
        print("note: %d changed files are not committed and were not part of this. They will not be delivered." % len(left))
