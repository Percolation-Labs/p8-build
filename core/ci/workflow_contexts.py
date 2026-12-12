"""Every expression in a workflow, judged against the contexts GitHub allows where it sits.

    python3 core/ci/workflow_contexts.py <workflow.yml>...

GitHub refuses a whole workflow file when an expression reads a context that is not available in that
position, and the refusal arrives as a run with no jobs. The rule is short and is written here, so the
answer comes from a parse on any machine. actionlint judges more than this; core/ci/check-workflows.sh
runs it as well when it is installed.

Sources: the tables under "Contexts" and "Context availability" in the GitHub Actions documentation.
"""
from __future__ import annotations

import re
import sys

import yaml

# Where an expression sits, and the contexts it may NOT read there. A job's keys are read before any runner
# is given the job and before a step has run, so runner, env, steps and job are not there yet. The file's own
# env is read before even the jobs are known.
FORBIDDEN: dict[str, set[str]] = {
    "workflow env": {"needs", "strategy", "matrix", "runner", "env", "steps", "job", "jobs"},
    "job env": {"runner", "env", "steps", "job"},
    "job if": {"runner", "env", "steps", "job"},
    "job runs-on": {"runner", "env", "steps", "job"},
    "job timeout-minutes": {"runner", "env", "steps", "job"},
    "job strategy": {"runner", "env", "steps", "job", "needs"},
    "job continue-on-error": {"runner", "env", "steps", "job"},
}

CONTEXT = re.compile(r"\$\{\{(.*?)\}\}", re.S)
NAME = re.compile(r"(?:^|[^.\w])([a-z]+)\s*\.")


def contexts(text: str) -> set[str]:
    """The context names an expression reads, such as github, needs, matrix or runner."""
    found: set[str] = set()
    for expression in CONTEXT.findall(text):
        found |= set(NAME.findall(expression))
    return found


def strings(value: object) -> list[str]:
    """Every string inside a value, however deeply it is nested."""
    if isinstance(value, str):
        return [value]
    if isinstance(value, list):
        return [s for v in value for s in strings(v)]
    if isinstance(value, dict):
        return [s for v in value.values() for s in strings(v)]
    return []


def problems_in(where: str, value: object) -> list[str]:
    """What this position reads that it may not read there."""
    forbidden = FORBIDDEN[where]
    bad: list[str] = []
    for text in strings(value):
        for name in sorted(contexts(text) & forbidden):
            bad.append("%s reads the %s context, which is not available there: %s" % (where, name, text.strip()))
    return bad


def judge(path: str) -> list[str]:
    """Every problem in one workflow file: it does not parse, or an expression reads a context it may not."""
    try:
        with open(path) as f:
            flow = yaml.safe_load(f)
    except Exception as e:  # noqa: BLE001 - the message is for a person, whatever went wrong
        return ["%s: does not parse as YAML: %s" % (path, e)]
    if not isinstance(flow, dict) or not isinstance(flow.get("jobs"), dict):
        return ["%s: is not a workflow: it has no jobs" % path]
    bad = ["%s: %s" % (path, p) for p in problems_in("workflow env", flow.get("env", {}))]
    for name, job in flow["jobs"].items():
        if not isinstance(job, dict):
            bad.append("%s: job %s is not a job" % (path, name))
            continue
        for key in ("env", "if", "runs-on", "timeout-minutes", "strategy", "continue-on-error"):
            if key in job:
                bad += ["%s: job %s: %s" % (path, name, p) for p in problems_in("job " + key, job[key])]
    return bad


def main(paths: list[str]) -> int:
    """Judge every file named and print one line for each problem. 0 when there is none."""
    if not paths:
        print("usage: workflow_contexts.py <workflow.yml>...", file=sys.stderr)
        return 2
    bad = [p for path in paths for p in judge(path)]
    for line in bad:
        print(line)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
