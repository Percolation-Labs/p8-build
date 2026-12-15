"""Verifying: one commit checked and tested in a clean copy of exactly itself, and what that run cost."""
from __future__ import annotations

import io, json, os, shlex, shutil, subprocess, sys, tempfile
from contextlib import redirect_stderr, redirect_stdout
from dataclasses import asdict, dataclass, fields, replace

from p8lib.gitio import Args, ENTRY, Json, PREFIX, ROOT, SEAT, TOP, git, tree_of
from p8lib.check import cmd_check
from p8lib.record import event, held_now
from p8lib.delivery.surface import planned, remember, told
from p8lib.delivery.core import built

STORY_SECS = 20  # the most processor seconds one test file may cost in a clean copy
OWED = "P8_OWED"  # the tests a clean copy owes, as a JSON list

@dataclass(frozen=True)
class Verdict:
    """What a clean copy of a commit said. failure is why the work is not verified, or None when it is."""
    failure: str | None
    detail: str
    secs: float
    summary: str
    tests: list[str] | None = None  # the tests the run owed
    costs: dict[str, float] | None = None  # the processor seconds each test file cost, as traced, or None where the run was not traced

def verdict_of(line: str) -> Verdict:
    """The verdict a clean copy printed, by that copy's own tool. It may be newer than this one, as when a follow judges
    commits replayed on a trunk that changed the tool: a field this one does not know is passed over."""
    said = json.loads(line)
    return Verdict(**{k: said[k] for k in (f.name for f in fields(Verdict)) if k in said})

def owed_command(owed: str | None) -> list[str]:
    """What a clean copy runs: pytest on the tests the change owes. None owed runs nothing, and the schematic check
    has still judged the copy."""
    tests = json.loads(owed or "[]")
    return ["%s -B -m pytest -q -p no:cacheprovider %s" % (shlex.quote(sys.executable), " ".join(map(shlex.quote, tests)))] if tests else []

def run_commands(where: str, env: dict[str, str], commands: list[str]) -> Verdict:
    """Run the commands in a clean copy. The first that fails ends it. The time is the processor time the commands
    used, so a machine busy with other agents' work fails nobody."""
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
    return Verdict(None, "", secs, summary)

def checked() -> tuple[int, str, str]:
    """The schematic check of this copy, asked by this process, which is already this copy's own tool: its exit code
    and what it printed."""
    out, err, code = io.StringIO(), io.StringIO(), 0
    try:
        with redirect_stdout(out), redirect_stderr(err):
            cmd_check(Args())
    except SystemExit as stop:  # read as Python reads it when a process ends: None passes, words are printed and fail
        code = stop.code if isinstance(stop.code, int) else 0 if stop.code is None else 1
        err.write("" if isinstance(stop.code, int) or stop.code is None else "%s\n" % stop.code)
    return code, out.getvalue(), err.getvalue()

TRACER = "p8_calls"  # the plugin beside the tool's entry that measures what each test file costs

def tracing(env: dict[str, str], out: str) -> dict[str, str]:
    """The environment of the commands, asking pytest to write each test file's seconds into out when this tool carries the plugin."""
    tools = os.path.dirname(os.path.realpath(ENTRY))
    if not os.path.isfile(os.path.join(tools, TRACER + ".py")):
        return env
    path = [p for p in [tools, env.get("PYTHONPATH")] if p]
    plugins = [p for p in [env.get("PYTEST_PLUGINS"), TRACER] if p]
    return dict(env, PYTHONPATH=os.pathsep.join(path), PYTEST_PLUGINS=",".join(plugins), P8_CALLS_OUT=out)

def judged_calls(v: Verdict, out: str) -> Verdict:
    """The verdict with what each test file cost, and failed when one cost more than a story may."""
    try:
        with open(out) as f:
            raw = json.load(f)
    except (OSError, ValueError):
        return v
    v = replace(v, costs={t: float(r["secs"]) for t, r in raw.items() if "secs" in r})
    slow = costly(raw, STORY_SECS)
    if slow and v.failure is None:
        return replace(v, failure="p8: a test file cost more than %d seconds of processor, so this is not verified" % STORY_SECS, detail="\n".join(slow))
    return v

def costly(raw: dict[str, Json], budget: int) -> list[str]:
    """One line for each test file whose run cost more processor seconds than the budget, the costliest first. Every
    commit that owes a story pays for it, so the commit that made it slow is the one told."""
    over = sorted(((r.get("secs", 0.0), t) for t, r in raw.items() if r.get("secs", 0.0) > budget), reverse=True)
    return ["%s: %.1fs of processor, past the %ds a story may cost. Make the story cheaper, or split it." % (t, secs, budget) for secs, t in over]

def judge() -> None:
    """Run inside a clean copy, by the tool that judges it: the schematic check, then the tests the change owes. The
    verdict is the last line printed, as JSON. Settings and rules are this copy's own."""
    code, said, warned = checked()
    if code:
        v = Verdict("p8: the schematic check fails on the committed work, so this is not verified", said.strip() or warned.strip(), 0.0, "")
    else:
        owed = os.environ.pop(OWED, None)  # taken out, so no p8 that the tests run inherits this copy's list
        out = os.path.join(tempfile.mkdtemp(prefix="p8-calls-"), "calls.json")
        v = judged_calls(run_commands(ROOT, tracing(dict(os.environ), out), owed_command(owed)), out)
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

def clean_copy_verdict(head: str, tests: list[str]) -> Verdict:
    """Check and test one commit in a spare checkout of exactly that commit, judged by that checkout's own tool.
    No working file takes part, and neither does the working folder's tool when the tool is in the repository.
    tests are the ones the change owes."""
    work = tempfile.mkdtemp(prefix="p8-verify-")
    os.rmdir(work)
    git("worktree", "add", "-q", "--detach", work, head)
    where = os.path.join(work, PREFIX) if PREFIX else work
    env = dict(os.environ, P8_NO_RECORD="1", P8_OFFLINE="1", **{OWED: json.dumps(tests)})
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

def verified(agent: str, head: str, card: str | None = None, tier: str = "commit", since: str | None = None) -> Verdict:
    """The verdict on one commit: what a clean copy of exactly that commit said. The judgements that need no build
    are made before this, by each command at its own cheapest point, so nothing here is spent on work a cap or a
    boundary has already answered. [PHIL-22] The copy runs the tests this tier owes for what the change touched, less
    those that passed here on the same content, and a pass is remembered. A commit that passes is recorded as
    verified, with the card it is a commit of, or the one its agent holds when no card is named, so the processor
    seconds this run spent are read off that card and not matched by a name and a window."""
    plan = planned(tier, head, since)
    v = clean_copy_verdict(head, plan.tests)
    v = replace(v, summary=told(plan, v.summary))
    if v.failure is None:
        remember(plan, v.summary)
        event("verified", agent=agent, card=card or held_now(agent), tree=tree_of(head), commit=head[:8], secs=v.secs, summary=v.summary, mode="surface")
    return v
