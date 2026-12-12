#!/bin/sh
# Will the host load these workflows? The cheapest check there is, and it runs before a commit, not after a
# merge. GitHub refuses a whole file for an expression that reads a context it may not read there, and the
# refusal comes back as a run with no jobs, so nothing in the run says what was wrong.
#
#   check-workflows.sh [<file>...]        every .github/workflows/*.yml of this folder by default
#
# Two judges, in one command. actionlint knows every rule of a workflow and is the one to trust: it is run
# whenever it is on PATH. The context rule in workflow_contexts.py needs nothing but python3, so the fault
# that cost us a release is caught on any machine, installed or not.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
bad=0

if [ $# -gt 0 ]; then
  set -- "$@"
else
  set -- $(ls .github/workflows/*.yml .github/workflows/*.yaml 2>/dev/null)
  [ $# -gt 0 ] || { echo "check-workflows: there is no .github/workflows here, nothing to judge"; exit 0; }
fi

python3 "$here/workflow_contexts.py" "$@" || bad=1

if command -v actionlint >/dev/null 2>&1; then
  actionlint "$@" || bad=1
else
  echo "check-workflows: actionlint is not installed, so only the context rule was judged. To judge every rule: brew install actionlint, or go install github.com/rhysd/actionlint/cmd/actionlint@latest"
fi

[ "$bad" -eq 0 ] || { echo "check-workflows: a workflow above will not load on the host. Fix it before committing."; exit 1; }
echo "check-workflows: $# workflow(s) will load"
