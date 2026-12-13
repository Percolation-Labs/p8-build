#!/bin/sh
# Set the wait that batches the trunk build, once, on the host. An administrator of the repository runs it.
#
#   core/ci/environment.sh [<minutes>]        five by default
#
# The job quiet in .github/workflows/p8-build.yml names the environment trunk-quiet. Its wait timer holds that job
# before any runner is given it, so the wait costs no runner minutes, and a newer merge cancels the waiting job. Only
# main may use the environment. Without this, GitHub makes the environment at the first run with no wait.
set -eu
minutes="${1:-5}"
repo="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
gh api --silent -X PUT "repos/$repo/environments/trunk-quiet" --input - <<EOF
{"wait_timer": $minutes, "deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}
EOF
gh api --silent -X POST "repos/$repo/environments/trunk-quiet/deployment-branch-policies" -f name=main -f type=branch \
  || echo "environment: main may already be the branch allowed"
echo "environment: trunk-quiet on $repo waits $minutes minutes before the trunk build, for main only"
