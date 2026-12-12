"""Delivery: verify locally, deliver as a pull request written as an ADR, follow main, trace a break."""
from __future__ import annotations

from dataclasses import asdict, dataclass

import json, os, re, subprocess, sys, tempfile, time
from typing import Callable

from p8lib.gitio import Args, Done, ENTRY, PREFIX, ROOT, TOP, commit_at, git, git_out, identity_of, is_ancestor, local, tree_of
from p8lib.record import event, events
from p8lib.settings import setting
from p8lib.sync import has_origin, sync
from p8lib.jurisdiction import changed_paths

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

def carry_decision(title: str, body: str) -> None:
    """The decision goes into Git inside the message of the last commit of the pull request, as a block that starts
    "Decision:". A commit of its own with no file changed was tried first and the host dropped it on a rebase merge."""
    head = commit_at("HEAD")
    msg = git("log", "-1", "--format=%B", head).stdout.rstrip("\n")
    if "\nDecision: " in msg:
        return
    if git("branch", "-r", "--contains", head).stdout.strip():
        sys.exit("p8: the last commit is already on origin, so its message cannot carry the decision. Commit the work this decision delivers first.")
    parents = [x for p in git("log", "-1", "--format=%P", head).stdout.split() for x in ("-p", p)]
    message = with_decision(msg, "Decision: %s\n\n%s" % (title, body.strip()))
    new = git("commit-tree", tree_of(head), *parents, "-m", message, env=identity_of(head)).stdout.strip()
    git("update-ref", "-m", "p8 pr decision", "HEAD", new, head)

def deliver_branch(branch: str) -> None:
    """Push the work to origin as a branch, or make the branch locally when there is no origin."""
    if has_origin():
        git("push", "-q", "origin", "HEAD:refs/heads/" + branch)
        url = git("remote", "get-url", "origin").stdout.strip()
        url = url[:-4] if url.endswith(".git") else url
        print("pushed %s" % branch)
        print("open: %s/compare/main...%s?expand=1" % (url, branch))
    else:
        git("update-ref", "refs/heads/" + branch, "HEAD")
        print("no origin, so the branch %s was made locally" % branch)

def cmd_pr(a: Args) -> None:
    """Push the work as a branch. The description of the pull request is written in ADR language and is checked here.
    It is not kept as a file in the repository: the pull request is where a decision is recorded."""
    if not a.title.startswith("ADR: "):
        sys.exit("p8: a pull request title starts with 'ADR: ' and states the decision")
    with open(a.body) as f:
        body = f.read()
    gaps = adr_gaps(body)
    if gaps:
        sys.exit("p8: the description needs text under each of: %s. Missing or empty: %s" % (", ".join(ADR_SECTIONS), ", ".join(gaps)))
    if not any(e["kind"] == "verified" and e.get("tree") == tree_of("HEAD") for e in events()):
        sys.exit("p8: this exact work has not been verified. Run p8 verify first. The trunk build is not there to catch what you could have caught.")
    branch = "pr/" + a.name
    carry_decision(a.title[5:], body)
    deliver_branch(branch)
    event("pr", name=a.name, title=a.title, branch=branch)
    sync()

def cmd_find_break(a: Args) -> None:
    """The local, Python-only tracer: which commit broke the tests. Git bisect does the search in a spare worktree,
    so the shared directory is untouched. The central build does not use this. It traces a break with p8b trunk."""
    good = a.good or git("rev-list", "--max-parents=0", "HEAD").stdout.split()[0]
    work = tempfile.mkdtemp(prefix="p8-bisect-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, "HEAD")
    run: Callable[..., Done] = lambda *c: subprocess.run(["git", *c], cwd=work, capture_output=True, text=True)
    # A skipped test proves nothing, so a run with skips counts as broken here, as it does when a card closes.
    test = ("cd %s && out=$(%s -B -m pytest -q -x -p no:cacheprovider %s 2>&1); rc=$?; "
            "echo \"$out\" | tail -1 | grep -q skipped && exit 1; exit $rc") % (PREFIX or ".", sys.executable, a.tests)
    try:
        if subprocess.run(["sh", "-c", test], cwd=work, capture_output=True).returncode == 0:
            print("the tests pass at HEAD, nothing to find")
            return
        run("bisect", "start", "HEAD", good)
        out = run("bisect", "run", "sh", "-c", test).stdout
        first = [l for l in out.splitlines() if "is the first bad commit" in l]
        if not first:
            sys.exit("p8: bisect found no single commit. Is %s really good?" % good[:8])
        sha = first[0].split()[0]
        body = git("log", "-1", "--format=%h %s%n%b", sha).stdout
        who = [l for l in body.splitlines() if l.startswith(("Card: ", "Agent: "))]
        print("first bad commit: " + body.splitlines()[0])
        print("\n".join(who) if who else "made by the design stage, outside any card")
        event("break_found", commit=sha[:8], card=next((l[6:] for l in who if l.startswith("Card: ")), None))
    finally:
        run("bisect", "reset")
        git("worktree", "remove", "--force", work, check=False)

def undelivered(mine: str, theirs: str) -> list[str]:
    """The local commits that main on origin does not hold yet, newest first. The tool stops if origin holds work
    this workspace never delivered."""
    base = git("merge-base", mine, theirs, check=False).stdout.strip()
    local = git("rev-list", "--first-parent", ("%s..%s" % (base, mine)) if base else mine).stdout.split()
    want = tree_of(theirs)
    delivered = next((c for c in local if tree_of(c) == want), None)
    if delivered is None and tree_of(base or mine) != want and local:
        sys.exit("p8: main on origin holds work this workspace never delivered. Following that needs a real merge, which v0 does not do in a shared directory.")
    return local[:local.index(delivered)] if delivered else local

def replayed_on(onto: str, later: list[str]) -> str:
    """The same trees on a new parent, so files and index stay as they are."""
    new = onto
    for c in reversed(later):
        new = git("commit-tree", tree_of(c), "-p", new, "-m", git("log", "-1", "--format=%B", c).stdout, env=identity_of(c)).stdout.strip()
    return new

def unlanded(ref: str) -> list[str]:
    """The commits of a branch that change a file and whose change main on origin does not hold. A rebase lands a
    commit as a new one, so a change is matched by what it does to the files, never by its hash."""
    extra = [l[2:] for l in git("cherry", "refs/remotes/origin/main", ref).stdout.splitlines() if l.startswith("+")]
    return [c for c in extra if git("diff-tree", "-r", "--root", "--no-commit-id", "--name-only", c).stdout.strip()]

def landed_branches() -> list[str]:
    """The pr/* branches on origin that main on origin now holds in full."""
    git("fetch", "-q", "--prune", "origin", "+refs/heads/pr/*:refs/remotes/origin/pr/*", check=False)
    refs = git("for-each-ref", "--format=%(refname)", "refs/remotes/origin/pr/").stdout.split()
    return [r[len("refs/remotes/origin/"):] for r in refs if not unlanded(r)]

def say_landed() -> None:
    """Name the pull request branches that main on origin holds in full."""
    landed = landed_branches()
    if landed:
        print("fully in main on origin: %s. p8 does not delete a branch on origin. A person may." % ", ".join(landed))

def cmd_follow(a: Args) -> None:
    """Bring the workspace's main in step with main on origin after a pull request has landed.
    No working file is touched. Local commits that origin does not have yet are replayed on top.
    It ends by naming the pr/* branches on origin that main now holds in full."""
    if not has_origin():
        sys.exit("p8: no origin to follow")
    git("fetch", "-q", "origin", "+refs/heads/main:refs/remotes/origin/main")
    mine, theirs = commit_at("HEAD"), commit_at("refs/remotes/origin/main")
    if mine == theirs or is_ancestor(theirs, mine):
        print("main already holds everything on origin")
    else:
        follow_main(mine, theirs)
    say_landed()

def follow_main(mine: str, theirs: str) -> None:
    """Put the local commits origin does not have on top of main on origin, without touching a file."""
    later = undelivered(mine, theirs)
    new = replayed_on(theirs, later)
    if tree_of(new) != tree_of(mine):
        sys.exit("p8: following would change files in the shared directory, so nothing was moved")
    git("update-ref", "-m", "p8 follow", "HEAD", new, mine)
    event("follow", onto=theirs[:8], replayed=len(later))
    print("main now sits on origin (%s) with %d local commits replayed on top" % (theirs[:8], len(later)))

@dataclass(frozen=True)
class Verdict:
    """What a clean copy of a commit said. failure is why the work is not verified, or None when it is."""
    failure: str | None
    detail: str
    secs: float
    summary: str

def run_commands(where: str, env: dict[str, str]) -> Verdict:
    """Run every command of verify.commands in a clean copy, inside the time budget in total. The first that fails ends it."""
    budget = setting("testing.local_budget_secs", where)  # the settings are read from the clean copy too
    secs, summary = 0.0, ""
    for cmd in setting("verify.commands", where):
        t0 = time.time()
        r = subprocess.run(cmd, shell=True, cwd=where, capture_output=True, text=True, env=env)
        secs = round(secs + time.time() - t0, 2)
        if r.returncode:
            tail = "\n".join((r.stdout.strip() or r.stderr.strip()).splitlines()[-15:])
            return Verdict("p8: `%s` fails on the committed work, so this is not verified" % cmd, tail, secs, "")
        if secs > budget:
            return Verdict("p8: verification took %.0fs and the budget is %ds. Make it faster or do less before you deliver." % (secs, budget), "", secs, "")
        summary = (r.stdout.strip().splitlines() or [""])[-1]
    return Verdict(None, "", secs, summary)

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

def verified(agent: str, head: str) -> Verdict:
    """The verdict on one commit. A commit that passes is recorded as verified, so p8 pr will deliver it."""
    v = clean_copy_verdict(head)
    if v.failure is None:
        event("verified", agent=agent, tree=tree_of(head), secs=v.secs, summary=v.summary)
    return v

def cmd_verify(a: Args) -> None:
    """What a contributor owes before delivering: the schematic check and every command of verify.commands, on their
    own machine, inside the time budget. It tests the committed work in a spare checkout, never the working directory,
    so what is verified is exactly what will be delivered. Nothing here runs on a pull request or a branch."""
    v = verified(a.agent, commit_at("HEAD"))
    if v.failure:
        print(v.detail)
        sys.exit(v.failure)
    left = [p for p in changed_paths() if not git("ls-files", "--error-unmatch", "--", p, check=False).returncode]
    print("verified in %.2fs (budget %ds): %s" % (v.secs, setting("testing.local_budget_secs"), v.summary))
    if left:
        print("note: %d changed files are not committed and were not part of this. They will not be delivered." % len(left))
