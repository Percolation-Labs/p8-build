"""Verifying: one commit checked and tested in a clean copy of exactly itself, and what that run cost."""
from __future__ import annotations

import io, json, os, shlex, shutil, subprocess, sys, tempfile
from contextlib import redirect_stderr, redirect_stdout
from dataclasses import asdict, dataclass, fields, replace

from p8lib.gitio import Args, ENTRY, Json, PREFIX, ROOT, SEAT, TOP, git, schematic, tree_of
from p8lib.check import cmd_check
from p8lib.check.stories import keep, problems, traced
from p8lib.record import event, held_now
from p8lib.settings import setting, verify_mode
from p8lib.delivery.budget import Baseline, Cost, after_run, before_run, compared, cost_here, keep_cost, weighed
from p8lib.delivery.surface import planned, remember, told
from p8lib.delivery.core import built

OWED = "P8_OWED"  # the tests a clean copy owes, as a JSON list, when verify.mode is not strict

@dataclass(frozen=True)
class Verdict:
    """What a clean copy of a commit said. failure is why the work is not verified, or None when it is."""
    failure: str | None
    detail: str
    secs: float
    summary: str
    budget: float = 0.0  # the setting in that clean copy, for whoever weighs the seconds. A copy that names none is not weighed
    tests: list[str] | None = None  # the tests the run owed, or None when it ran every command of verify.commands
    calls: dict[str, Json] | None = None  # what each test file the run traced called, by p8lib.check.stories.traced
    costs: dict[str, float] | None = None  # the processor seconds each test file cost, as traced, or None where the run was not traced

def verdict_of(line: str) -> Verdict:
    """The verdict a clean copy printed, by that copy's own tool. It may be newer than this one, as when a follow judges
    commits replayed on a trunk that changed the tool: a field this one does not know is passed over."""
    said = json.loads(line)
    return Verdict(**{k: said[k] for k in (f.name for f in fields(Verdict)) if k in said})

def owed_commands(where: str, owed: str | None) -> list[str]:
    """What a clean copy runs: every command of verify.commands, or pytest on the tests the change owes when the
    caller named them. None owed runs nothing, and the schematic check has still judged the copy."""
    if owed is None:
        return setting("verify.commands", where)
    tests = json.loads(owed)
    return ["%s -B -m pytest -q -p no:cacheprovider %s" % (shlex.quote(sys.executable), " ".join(map(shlex.quote, tests)))] if tests else []

def run_commands(where: str, env: dict[str, str], commands: list[str]) -> Verdict:
    """Run every command in a clean copy. The first that fails ends it. What they cost in total is
    reported with the budget and weighed by the caller, who knows what the trunk cost before. The time is the processor time the commands used, so a machine busy with other agents' work fails nobody."""
    budget = setting("testing.local_budget_secs", where)  # the settings are read from the clean copy too
    secs, summary = 0.0, ""
    for cmd in commands:
        t0 = os.times()
        r = subprocess.run(cmd, shell=True, cwd=where, capture_output=True, text=True, env=env)
        t1 = os.times()
        secs = round(secs + t1.children_user + t1.children_system - t0.children_user - t0.children_system, 2)
        if r.returncode:
            tail = "\n".join((r.stdout.strip() or r.stderr.strip()).splitlines()[-15:])
            return Verdict("p8: `%s` fails on the committed work, so this is not verified" % cmd, tail, secs, "")
        summary = (r.stdout.strip().splitlines() or [""])[-1]
    return Verdict(None, "", secs, summary, budget)

def checked() -> tuple[int, str, str]:
    """The schematic check of this copy, run in this process, which is already this copy's own tool: its exit code
    and what it printed. Starting another Python only to import the same tool again cost more than the check."""
    out, err, code = io.StringIO(), io.StringIO(), 0
    try:
        with redirect_stdout(out), redirect_stderr(err):
            cmd_check(Args())
    except SystemExit as stop:  # read as Python reads it when a process ends: None passes, words are printed and fail
        code = stop.code if isinstance(stop.code, int) else 0 if stop.code is None else 1
        err.write("" if isinstance(stop.code, int) or stop.code is None else "%s\n" % stop.code)
    return code, out.getvalue(), err.getvalue()

TRACER = "p8_calls"  # the plugin beside the tool's entry that traces what each test file calls

def tracing(env: dict[str, str], out: str) -> dict[str, str]:
    """The environment of the commands, asking pytest to trace into out when this tool carries the tracer."""
    tools = os.path.dirname(os.path.realpath(ENTRY))
    if not os.path.isfile(os.path.join(tools, TRACER + ".py")):
        return env
    path = [p for p in [tools, env.get("PYTHONPATH")] if p]
    plugins = [p for p in [env.get("PYTEST_PLUGINS"), TRACER] if p]
    return dict(env, PYTHONPATH=os.pathsep.join(path), PYTEST_PLUGINS=",".join(plugins), P8_CALLS_OUT=out)

def judged_calls(v: Verdict, out: str) -> Verdict:
    """The verdict with what each test file called, and failed when a story declares a module it never called
    into: the surface would owe it to a change it cannot prove."""
    try:
        with open(out) as f:
            raw = json.load(f)
    except (OSError, ValueError):
        return v
    texts = {}
    for test in raw:
        with open(os.path.join(ROOT, test)) as f:
            texts[test] = f.read()
    s = schematic()
    calls = traced(raw, texts, s)
    v = replace(v, costs={t: float(r["secs"]) for t, r in raw.items() if "secs" in r})
    bad, slow = problems(calls, texts, s), costly(raw, setting("testing.story_budget_secs", ROOT))
    if bad and v.failure is None:
        return replace(v, failure="p8: a story declares a module it never calls into, so this is not verified", detail="\n".join(bad), calls=calls)
    if slow and v.failure is None:
        return replace(v, failure="p8: a test file cost more than testing.story_budget_secs, so this is not verified", detail="\n".join(slow), calls=calls)
    return replace(v, calls=calls)

def costly(raw: dict[str, Json], budget: int) -> list[str]:
    """One line for each test file whose run cost more processor seconds than the budget, the costliest first. Every
    commit that owes a story pays for it, so the commit that made it slow is the one told."""
    over = sorted(((r.get("secs", 0.0), t) for t, r in raw.items() if r.get("secs", 0.0) > budget), reverse=True)
    return ["%s: %.1fs of processor, past the %ds of testing.story_budget_secs. Make the story cheaper, or split it." % (t, secs, budget) for secs, t in over]

def judge() -> None:
    """Run inside a clean copy, by the tool that judges it: the schematic check, then every command of
    verify.commands. The verdict is the last line printed, as JSON. Settings and rules are this copy's own."""
    code, said, warned = checked()
    if code:
        v = Verdict("p8: the schematic check fails on the committed work, so this is not verified", said.strip() or warned.strip(), 0.0, "")
    else:
        owed = os.environ.pop(OWED, None)  # taken out, so no p8 that the tests run inherits this copy's list
        out = os.path.join(tempfile.mkdtemp(prefix="p8-calls-"), "calls.json")
        v = judged_calls(run_commands(ROOT, tracing(dict(os.environ), out), owed_commands(ROOT, owed)), out)
        shutil.rmtree(os.path.dirname(out), ignore_errors=True)
    print(json.dumps(asdict(v)))

JUDGE = "import sys; sys.path.insert(0, sys.argv[1]); from p8lib.delivery import judge; judge()"

def tool_for(work: str) -> str:
    """The folder of the tool that judges a clean copy. A tool kept in the repository is judged as committed: the
    clean copy's own tool runs, never the shared folder's, whose files may be another agent's unfinished work.
    A tool installed outside the repository is nobody's work in progress and judges as it is."""
    running, tools = os.path.dirname(os.path.realpath(ENTRY)), os.path.dirname(os.path.realpath(SEAT))
    if not tools.startswith(TOP + os.sep):
        return running
    own = os.path.join(work, os.path.relpath(tools, TOP))
    return own if os.path.isdir(os.path.join(own, "p8lib")) else running  # a commit that holds no tool has none to offer

def clean_copy_verdict(head: str, tests: list[str] | None = None) -> Verdict:
    """Check and test one commit in a spare checkout of exactly that commit, judged by that checkout's own tool.
    No working file takes part, and neither does the working folder's tool when the tool is in the repository.
    tests are the ones the change owes, or None for every command of verify.commands."""
    work = tempfile.mkdtemp(prefix="p8-verify-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, head)
    where = os.path.join(work, PREFIX) if PREFIX else work
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1", **({} if tests is None else {OWED: json.dumps(tests)}))
    try:
        why, secs = built(work, head)  # the stories run the p8b a user runs, never only the Python path
        if why:
            return Verdict(why.split("\n", 1)[0], why, secs, "", tests=tests)
        r = subprocess.run([sys.executable, "-B", "-c", JUDGE, tool_for(os.path.realpath(work))], cwd=where, capture_output=True, text=True, env=env)
        try:
            v = verdict_of((r.stdout.strip().splitlines() or [""])[-1])
            return replace(v, tests=tests, secs=round(v.secs + secs, 2))
        except (ValueError, TypeError):
            return Verdict("p8: the committed tool could not judge the committed work, so this is not verified", r.stderr.strip() or r.stdout.strip(), 0.0, "")
    finally:
        git("worktree", "remove", "--force", work, check=False)

def in_tree(commit: str, path: str) -> bool:
    """Whether a file of the project is in a commit."""
    return git("cat-file", "-e", "%s:%s" % (commit, PREFIX + path), check=False).returncode == 0

def parent_of(head: str) -> str | None:
    """The commit before this one, or None for the first."""
    return git("rev-parse", "-q", "--verify", head + "^", check=False).stdout.strip() or None

def cost_before(head: str, now: Cost, owed: dict[str, float]) -> Baseline | None:
    """What the stories this commit owed cost before it, on this machine, against what they cost now, at rest. Each
    story's own kept cost is the reference; only the stories this machine never saw stand are run, on the commit's
    parent, under the load this commit ran under, so now tells their speed too. A story the parent lacks is new and
    cost nothing before. None when the parent's run does not pass."""
    kept, parent = cost_here().files, parent_of(head)
    present = [t for t in sorted(owed) if parent and in_tree(parent, t)]
    unseen = [t for t in present if t not in kept]
    if parent is None or not unseen:
        return compared(now.rested(owed), kept)
    v = clean_copy_verdict(parent, unseen)
    if v.failure is None and v.costs is None:  # the parent's own tool traces no story's seconds
        return whole_before(head, now, present)
    return None if v.failure else compared(now.rested(owed), {**kept, **now.rested(v.costs or {})})

def whole_before(head: str, now: Cost, tests: list[str] | None) -> Baseline | None:
    """Where a run was not traced story by story: the same owed tests run whole on the parent, under this load, and
    the two runs compared whole."""
    parent = parent_of(head)
    v = clean_copy_verdict(parent, tests) if parent else None
    if v is None or v.failure:
        return None
    return Baseline(now.at_rest() or 0.0, replace(now, secs=v.secs).at_rest() or 0.0, [])

def in_budget(v: Verdict, head: str, before: float | None) -> Verdict:
    """The verdict with its seconds weighed, and stated as they would be with this machine at rest. before is what the
    fixed job took before the run. One that stands is what the next commit on this machine is weighed against."""
    if v.failure or not v.budget:
        return v
    run = after_run(v.secs, v.budget, before)
    now = replace(run, files=run.rested(v.costs or {}))
    secs = now.at_rest() or v.secs
    refused, note = weighed(secs, v.budget, lambda: whole_before(head, run, v.tests) if v.costs is None else cost_before(head, run, v.costs))
    if note:
        print(note)
    if refused is None:
        keep_cost(now)
    elif secs != v.secs:
        head_line, _, grown = refused.partition("\n")
        refused = head_line + " Every figure is for this machine at rest. The run itself took %.0fs, because the machine was busy." % v.secs + ("\n" + grown if grown else "")
    return replace(v, failure=refused, secs=secs)

def weighed_for(tier: str, v: Verdict, head: str, before: float | None) -> Verdict:
    """The run's seconds weighed against testing.local_budget_secs, for a commit only. A commit owes the tests of
    what it touched, so its run is its own cost, and it is weighed against the cost before it. A delivery owes the
    tests of every verified commit since main, so its sum grows with the backlog and says nothing about any one change:
    each of those commits was weighed when it was made, and every run still has each story file weighed against
    testing.story_budget_secs, which names the slow one."""
    return in_budget(v, head, before) if tier == "commit" else v

def verified(agent: str, head: str, card: str | None = None, tier: str = "commit", since: str | None = None) -> Verdict:
    """The verdict on one commit: what a clean copy of exactly that commit said. The judgements that need no build
    are made before this, by each command at its own cheapest point, so nothing here is spent on work a cap or a
    boundary has already answered. [PHIL-22] Under verify.mode strict the copy runs every command of
    verify.commands. Otherwise it runs the tests this tier owes for what the change touched, less those that passed
    here on the same content, and a pass is remembered. A commit that passes is recorded as verified, with the card
    it is a commit of, or the one its agent holds when no card is named, so the processor seconds this run spent are read off that card and not matched by a name and a window."""
    mode = verify_mode()  # the setting, or the stricter mode the watchdog stepped to
    plan = None if mode == "strict" else planned(mode, tier, head, since)
    before = before_run(setting("testing.local_budget_secs")) if tier == "commit" else None  # taken first, on either side of the run
    v = weighed_for(tier, clean_copy_verdict(head, None if plan is None else plan.tests), head, before)
    if v.calls:
        keep(v.calls, head)
    if plan is not None:
        v = replace(v, summary=told(plan, v.summary))
        if v.failure is None:
            remember(plan, v.summary)
    if v.failure is None:
        event("verified", agent=agent, card=card or held_now(agent), tree=tree_of(head), commit=head[:8], secs=v.secs, summary=v.summary, mode=mode)
    return v
