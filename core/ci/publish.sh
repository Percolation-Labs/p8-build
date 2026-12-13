#!/bin/sh
# After a build of the trunk on a runner: record the build in Git and publish the record.
# `p8b mark` adds one commit to the branch p8-builds and, when the gates passed, moves the project's p8-good to the
# built commit. This script pushes those two branches and nothing else. Run it from inside the project.
# A developer does not run it: only the central build of the trunk says which trunk is good (ADR 0005).
set -eu
repo="$(git rev-parse --show-toplevel)"

# Only a commit that is on the trunk may be recorded as a build of the trunk.
if git -C "$repo" rev-parse -q --verify refs/remotes/origin/main >/dev/null \
   && ! git -C "$repo" merge-base --is-ancestor HEAD refs/remotes/origin/main; then
  echo "publish: HEAD is not on origin/main, so this build is not recorded"
  exit 0
fi

p8b mark

git -C "$repo" push --quiet origin refs/heads/p8-builds:refs/heads/p8-builds
# Each project keeps its own last clean trunk (p8-good for the top project, p8-good-<name> for one in a folder).
# Not forced. If origin already holds a later good trunk, this older one must not replace it.
goods="$(git -C "$repo" for-each-ref --format='%(refname:short)' 'refs/heads/p8-good*')"
for good in $goods; do
  git -C "$repo" push --quiet origin "refs/heads/$good:refs/heads/$good" || echo "publish: $good on origin is already ahead, left as it is"
done
echo "publish: pushed p8-builds${goods:+ and }$(echo $goods)"
