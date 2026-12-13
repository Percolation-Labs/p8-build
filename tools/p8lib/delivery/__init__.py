"""Delivery: verify locally, deliver as a pull request written as an ADR, trace a break. Its other parts are
landing, scratch, view, finished, following, tidying, cheap and tracing."""
from __future__ import annotations

from dataclasses import asdict, dataclass, replace

import json, os, re, subprocess, sys, tempfile

from p8lib.gitio import Args, ENTRY, PREFIX, ROOT, TOP, commit_at, git, git_out, identity_of, tree_of
from p8lib.record import event, events, held_now
from p8lib.settings import setting
from p8lib.sync import has_origin, sync
from p8lib.jurisdiction import changed_paths
from p8lib.delivery.budget import Cost, after_run, before_run, cost_here, keep_cost, weighed
from p8lib.delivery.cheap import TOOL_FIRST, cheap_findings
from p8lib.delivery.tracing import trace

HOOK = """#!/bin/sh
# Installed by p8 guard. Refuses a push to main while delivery.pull_requests is true.
exec python3 "%s" pre-push "$@"
"""

def cmd_guard(a: Args) -> None:
    """Install the hook that refuses a push to main while pull requests are required."""
    hooks = os.path.join(git_out("rev-parse", "--absolute-git-dir"), "hooks")
    os.makedirs(hooks, exist_ok=True)
    path = os.path.join(hooks, "pre-push")
    with open(path, "w") as f:
        f.write(HOOK % ENTRY)
    os.chmod(path, 0o755)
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
    them on top once the branch has landed. The name is bare: a leading pr/ is refused before any work."""
    if a.name.startswith("pr/"):
        sys.exit("p8: pass a bare pull request name without the 'pr/' prefix; p8 adds it. Nothing was delivered.")
    if not a.title.startswith("ADR: "):
        sys.exit("p8: a pull request title starts with 'ADR: ' and states the decision")
    with open(a.body) as f:
        body = f.read()
    gaps = adr_gaps(body)
    if gaps:
        sys.exit("p8: the description needs text under each of: %s. Missing or empty: %s" % (", ".join(ADR_SECTIONS), ", ".join(gaps)))
    commit, later = newest_verified()
    if git("branch", "-r", "--contains", commit).stdout.strip():  # asked first: a landed commit carries a decision already
        sys.exit("p8: this work has not been verified. The newest verified commit, %s, is already on origin and the %d commits "
                 "made since have not passed p8 verify, so there is nothing to deliver. Run p8 verify first." % (commit[:8], later))
    branch = "pr/" + a.name
    deliver_branch(branch, decided(commit, a.title[5:], body))
    if later:
        print("delivered up to %s, the newest verified commit. %d later commits wait for the next round: p8 verify, then p8 pr." % (commit[:8], later))
    event("pr", name=a.name, title=a.title, branch=branch, commit=commit[:8], waiting=later)
    sync()

def cmd_find_break(a: Args) -> None:
    """The local, Python-only tracer: which commit broke the tests. Git bisect does the search in a spare worktree,
    so the shared directory is untouched. It names a commit only when it tested that commit and the one before it,
    and says what it could not test instead. The central build does not use this. It traces a break with p8b trunk."""
    trace(a.good, a.tests)

@dataclass(frozen=True)
class Verdict:
    """What a clean copy of a commit said. failure is why the work is not verified, or None when it is."""
    failure: str | None
    detail: str
    secs: float
    summary: str
    budget: float = 0.0  # the setting in that clean copy, for whoever weighs the seconds. A copy that names none is not weighed

def run_commands(where: str, env: dict[str, str]) -> Verdict:
    """Run every command of verify.commands in a clean copy. The first that fails ends it. What they cost in total is
    reported with the budget and weighed by the caller, who knows what the trunk cost before. The time is the processor time the commands used, so a machine busy with other agents' work fails nobody."""
    budget = setting("testing.local_budget_secs", where)  # the settings are read from the clean copy too
    secs, summary = 0.0, ""
    for cmd in setting("verify.commands", where):
        t0 = os.times()
        r = subprocess.run(cmd, shell=True, cwd=where, capture_output=True, text=True, env=env)
        t1 = os.times()
        secs = round(secs + t1.children_user + t1.children_system - t0.children_user - t0.children_system, 2)
        if r.returncode:
            tail = "\n".join((r.stdout.strip() or r.stderr.strip()).splitlines()[-15:])
            return Verdict("p8: `%s` fails on the committed work, so this is not verified" % cmd, tail, secs, "")
        summary = (r.stdout.strip().splitlines() or [""])[-1]
    return Verdict(None, "", secs, summary, budget)

def judge() -> None:
    """Run inside a clean copy, by the tool that judges it: the schematic check, then every command of
    verify.commands. The verdict is the last line printed, as JSON. Settings and rules are this copy's own."""
    chk = subprocess.run([sys.executable, ENTRY, "check"], cwd=ROOT, capture_output=True, text=True)
    if chk.returncode:
        v = Verdict("p8: the schematic check fails on the committed work, so this is not verified", chk.stdout.strip() or chk.stderr.strip(), 0.0, "")
    else:
        v = run_commands(ROOT, dict(os.environ))
    print(json.dumps(asdict(v)))

JUDGE = "import sys; sys.path.insert(0, sys.argv[1]); from p8lib.delivery import judge; judge()"

def tool_for(work: str) -> str:
    """The folder of the tool that judges a clean copy. A tool kept in the repository is judged as committed: the
    clean copy's own tool runs, never the shared folder's, whose files may be another agent's unfinished work.
    A tool installed outside the repository is nobody's work in progress and judges as it is."""
    tools = os.path.dirname(os.path.realpath(ENTRY))
    if not tools.startswith(TOP + os.sep):
        return tools
    own = os.path.join(work, os.path.relpath(tools, TOP))
    return own if os.path.isdir(os.path.join(own, "p8lib")) else tools  # a commit that holds no tool has none to offer

def clean_copy_verdict(head: str) -> Verdict:
    """Check and test one commit in a spare checkout of exactly that commit, judged by that checkout's own tool.
    No working file takes part, and neither does the working folder's tool when the tool is in the repository."""
    work = tempfile.mkdtemp(prefix="p8-verify-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, head)
    where = os.path.join(work, PREFIX) if PREFIX else work
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1")
    try:
        r = subprocess.run([sys.executable, "-B", "-c", JUDGE, tool_for(os.path.realpath(work))], cwd=where, capture_output=True, text=True, env=env)
        try:
            return Verdict(**json.loads((r.stdout.strip().splitlines() or [""])[-1]))
        except (ValueError, TypeError):
            return Verdict("p8: the committed tool could not judge the committed work, so this is not verified", r.stderr.strip() or r.stdout.strip(), 0.0, "")
    finally:
        git("worktree", "remove", "--force", work, check=False)

def cost_before(head: str, now: Cost) -> float | None:
    """What verification cost before a commit, on this machine: what the last commit that stood cost here, or a run
    of the commit's parent when this machine has verified nothing yet or did not measure its own speed then. The
    parent runs under the load this commit ran under, so now tells its speed too. None when the parent does not pass."""
    known = cost_here()
    if known.reference:
        return replace(known, rest=now.rest).at_rest()
    parent = git("rev-parse", "-q", "--verify", head + "^", check=False).stdout.strip()
    v = clean_copy_verdict(parent) if parent else None
    return replace(now, secs=v.secs).at_rest() if v and v.failure is None else None

def in_budget(v: Verdict, head: str, before: float | None) -> Verdict:
    """The verdict with its seconds weighed, and stated as they would be with this machine at rest. before is what the
    fixed job took before the run. One that stands is what the next commit on this machine is weighed against."""
    if v.failure or not v.budget:
        return v
    now = after_run(v.secs, v.budget, before)
    secs = now.at_rest() or v.secs
    refused, note = weighed(secs, v.budget, lambda: cost_before(head, now))
    if note:
        print(note)
    if refused is None:
        keep_cost(now)
    elif secs != v.secs:
        refused += " Both figures are for this machine at rest. The run itself took %.0fs, because the machine was busy." % v.secs
    return replace(v, failure=refused, secs=secs)

def verified(agent: str, head: str) -> Verdict:
    """The verdict on one commit: what a clean copy of exactly that commit said. The judgements that need no build
    are made before this, by each command at its own cheapest point, so nothing here is spent on work a cap or a
    boundary has already answered. [PHIL-22] A commit that passes is recorded as verified, with the card its agent
    holds, so the processor seconds this run spent are read off that card and not matched by a name and a window."""
    before = before_run(setting("testing.local_budget_secs"))  # taken first, so it is measured on either side of the run
    v = in_budget(clean_copy_verdict(head), head, before)
    if v.failure is None:
        event("verified", agent=agent, card=held_now(agent), tree=tree_of(head), commit=head[:8], secs=v.secs, summary=v.summary)
    return v

def cmd_verify(a: Args) -> None:
    """What a contributor owes before delivering: the schematic check and every command of verify.commands, on their
    own machine, inside the time budget. It tests the committed work in a spare checkout, never the working directory,
    so what is verified is exactly what will be delivered. Nothing here runs on a pull request or a branch."""
    head = commit_at("HEAD")
    found = cheap_findings(head)  # the cheapest point of this command: nothing is built over a cap or a boundary
    if found:
        print("\n".join(found))
        sys.exit(TOOL_FIRST)
    v = verified(a.agent, head)
    if v.failure:
        print(v.detail)
        sys.exit(v.failure)
    left = [p for p in changed_paths() if not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    print("verified in %.2fs of processor time (budget %ds): %s" % (v.secs, setting("testing.local_budget_secs"), v.summary))
    if left:
        print("note: %d changed files are not committed and were not part of this. They will not be delivered." % len(left))
