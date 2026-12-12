#!/bin/sh
# Will the host load these workflows? The cheapest check there is, and it runs before a commit, not after a
# merge. GitHub refuses a whole file for an expression that reads a context it may not read there, and the
# refusal comes back as a run with no jobs, so nothing in the run says what was wrong.
#
#   check-workflows.sh [<file>...]        every .github/workflows/*.yml of this folder by default
#
# Two judges, in one command, and each says so when it is not here. actionlint knows every rule of a workflow
# and is the one to trust: it is run whenever it is on PATH. The context rule in workflow_contexts.py needs a
# python3 with PyYAML, so the fault that cost us a release is caught on most machines, installed or not. A
# judge that is missing is said plainly and judges nothing: it never reads as a workflow the host will refuse.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
bad=0
judges=0

if [ $# -gt 0 ]; then
  set -- "$@"
else
  set -- $(ls .github/workflows/*.yml .github/workflows/*.yaml 2>/dev/null)
  [ $# -gt 0 ] || { echo "check-workflows: there is no .github/workflows here, nothing to judge"; exit 0; }
fi

if python3 -c 'import yaml' 2>/dev/null; then
  python3 "$here/workflow_contexts.py" "$@" || bad=1
  judges=$((judges + 1))
else
  echo "check-workflows: the python3 on PATH has no PyYAML, so the context rule was not judged. To judge it: python3 -m pip install pyyaml"
fi

if command -v actionlint >/dev/null 2>&1; then
  actionlint "$@" || bad=1
  judges=$((judges + 1))
else
  echo "check-workflows: actionlint is not installed, so that rule was not judged. To judge it: brew install actionlint, or go install github.com/rhysd/actionlint/cmd/actionlint@latest"
fi

[ "$bad" -eq 0 ] || { echo "check-workflows: a workflow above will not load on the host. Fix it before committing."; exit 1; }
[ "$judges" -gt 0 ] || { echo "check-workflows: no judge is on this machine, so the $# workflow(s) here were not judged"; exit 0; }
echo "check-workflows: $# workflow(s) will load"
