#!/bin/sh
# equivalence.sh REPO SCRATCH: the core's verdict (Contract.check through the Python pack) beside what
# tools/p8.py check prints, on examples/shop as it is and on a scratch copy with one violation of each rule planted.
# The two answers are compared as sets of lines: the core orders by path, the Python tool by directory walk.
# Exit 0 when both pairs agree. Nothing in REPO is changed.
set -eu
REPO=$(cd "$1" && pwd); SCRATCH=$2
HERE=$(cd "$(dirname "$0")" && pwd)
CORE=${P8_CORE:-$REPO/core}
export P8_PACKS=${P8_PACKS:-$CORE/packs} P8_OFFLINE=1 P8_NO_RECORD=1 PYTHONDONTWRITEBYTECODE=1
dune build --root "$CORE" ./test/contract/core_check.exe 2>&1
CHECK=$CORE/_build/default/test/contract/core_check.exe
mkdir -p "$SCRATCH"; rm -rf "$SCRATCH/planted"; mkdir -p "$SCRATCH/planted"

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

compare clean "$REPO/examples/shop"
mkdir "$SCRATCH/planted/shop"   # the tracked files only: what a build leaves behind is no part of the project
(cd "$REPO/examples/shop" && git ls-files -z | tar -c --null -T - -f -) | tar -x -C "$SCRATCH/planted/shop" -f -
git -C "$SCRATCH/planted" init -q   # both tools find a project through its Git working tree
python3 "$HERE/plant.py" "$SCRATCH/planted/shop"
git -C "$SCRATCH/planted" add -A   # the caps are judged on tracked files
compare planted "$SCRATCH/planted/shop"
cat "$SCRATCH/planted.core.txt"
