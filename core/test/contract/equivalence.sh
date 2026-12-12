#!/bin/sh
# equivalence.sh REPO SCRATCH: the core's verdict (Contract.check through the Python pack) beside what
# tools/p8.py check prints, on examples/shop as it is and on a scratch copy with one violation of each rule planted.
# and on a third copy where the same violations are planted and not yet tracked by Git: whatever files the tool
# judges there, the core must judge the same. The two answers are compared as sets of lines: the core orders by path, the Python tool by directory walk.
# Exit 0 when all three pairs agree. P8_CORE_CHECK names a built core_check, and then nothing is built here. Nothing in REPO is changed.
set -eu
REPO=$(cd "$1" && pwd); SCRATCH=$2
HERE=$(cd "$(dirname "$0")" && pwd)
CORE=${P8_CORE:-$REPO/core}
export P8_PACKS=${P8_PACKS:-$CORE/packs} P8_OFFLINE=1 P8_NO_RECORD=1 PYTHONDONTWRITEBYTECODE=1
CHECK=${P8_CORE_CHECK:-$CORE/_build/default/test/contract/core_check.exe}
[ -n "${P8_CORE_CHECK:-}" ] || dune build --root "$CORE" ./test/contract/core_check.exe 2>&1
mkdir -p "$SCRATCH"; rm -rf "$SCRATCH/planted" "$SCRATCH/unput"

compare() { # name, project folder
  set +e
  "$CHECK" "$2" > "$SCRATCH/$1.core.txt"; core=$?
  (cd "$2" && python3 "$REPO/tools/p8.py" check) > "$SCRATCH/$1.python.txt"; py=$?
  set -e
  [ "$py" = 0 ] && : > "$SCRATCH/$1.python.txt"   # the two tools word "all is well" differently; no lines means no violations
  [ "$core" = 0 ] && : > "$SCRATCH/$1.core.txt"
  sort "$SCRATCH/$1.core.txt" > "$SCRATCH/$1.core.sorted"; sort "$SCRATCH/$1.python.txt" > "$SCRATCH/$1.python.sorted"
  echo "== $1: core exit $core with $(wc -l < "$SCRATCH/$1.core.txt") violations, python exit $py with $(wc -l < "$SCRATCH/$1.python.txt") violations"
  if [ "$core" = "$py" ] && diff "$SCRATCH/$1.core.sorted" "$SCRATCH/$1.python.sorted"; then echo "   same"; else echo "   DIFFERENT"; return 1; fi
}
copy() { # name: a scratch repository that holds the tracked files of the shop, all tracked there too
  mkdir -p "$SCRATCH/$1/shop"   # the tracked files only: what a build leaves behind is no part of the project
  (cd "$REPO/examples/shop" && git ls-files -z | tar -c --null -T - -f -) | tar -x -C "$SCRATCH/$1/shop" -f -
  git -C "$SCRATCH/$1" init -q   # both tools find a project through its Git working tree
  git -C "$SCRATCH/$1" add -A
}

compare clean "$REPO/examples/shop"
copy planted
python3 "$HERE/plant.py" "$SCRATCH/planted/shop"
git -C "$SCRATCH/planted" add -A
compare planted "$SCRATCH/planted/shop"
cat "$SCRATCH/planted.core.txt"
copy unput   # the new files of an agent that has not committed, and one file Git is told to ignore
python3 "$HERE/plant.py" "$SCRATCH/unput/shop"
echo "ignored_long.txt" >> "$SCRATCH/unput/shop/.gitignore"; seq 1 400 > "$SCRATCH/unput/shop/ignored_long.txt"
compare unput "$SCRATCH/unput/shop"
