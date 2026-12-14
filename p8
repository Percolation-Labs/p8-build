#!/bin/sh
# Runs the tool of the trunk, from its own copy under .git/p8/tool, and never the files beside this one. Agents share
# this folder and a put writes into it before anything is verified, so what lies here may be half of somebody's work.
# A copy is made once for each commit of the trunk, by tools/p8_trunk.py as that commit holds it. A checkout that Git
# linked at one commit, as p8 try and a verification make it, is nobody's shared folder and runs its own tool.
# P8_TOOL=<commit> runs the tool of another commit, and P8_TOOL=<folder> the one a folder holds under tools/.
case $0 in */*) here=${0%/*} ;; *) here=. ;; esac
asked=$P8_TOOL; unset P8_TOOL
beside() { exec python3 "$here/tools/p8.py" "$@"; }
[ -z "$asked" ] || [ ! -f "$asked/tools/p8.py" ] || exec python3 "$asked/tools/p8.py" "$@"

git=$here/.git; head=
if [ -f "$git" ]; then
  read -r _ git < "$git"  # gitdir: <path>
  case $git in /*) ;; *) git=$here/$git ;; esac
fi
[ ! -r "$git/HEAD" ] || read -r head < "$git/HEAD"
case $head in
  "ref: "*)
    ref=${head#ref: }; head=; common=$git
    [ ! -r "$git/commondir" ] || { read -r common < "$git/commondir"; case $common in /*) ;; *) common=$git/$common ;; esac; }
    [ ! -r "$common/$ref" ] || read -r head < "$common/$ref"
    [ -n "$head" ] || head=$(git --git-dir="$git" rev-parse -q --verify HEAD) ;;
  *) [ -n "$asked" ] || [ ! -f "$here/.git" ] || beside "$@" ;;
esac
[ -n "$head" ] || beside "$@"

kept=$git/p8/tool; at=; copy=
[ ! -r "$kept/at" ] || read -r at copy < "$kept/at"
if [ -n "$asked" ] || [ "$at" != "$head" ] || [ ! -f "$kept/$copy/tools/p8.py" ]; then
  git --git-dir="$git" cat-file -e "$head:tools/p8_trunk.py" 2>/dev/null || beside "$@"  # a commit from before the copies
  made=$(git --git-dir="$git" show "$head:tools/p8_trunk.py" | python3 -B - "$here" "$git" "$head" $asked); why=$?
  [ "$why" != 3 ] || beside "$@"  # a python3 too old for the tool, which p8.py says itself
  if [ -n "$made" ]; then copy=$made
  elif [ -n "$asked" ] || [ ! -f "$kept/$copy/tools/p8.py" ]; then
    echo "p8: no copy of the tool of ${asked:-$head} could be made, for the reason above. P8_TOOL=<commit> $0 runs the tool of another commit, and P8_TOOL=$here $0 the one in this folder." >&2
    exit 1
  else echo "p8: no copy of the trunk's tool could be made, for the reason above, so this is the last one that was. P8_TOOL=<commit> $0 runs the tool of another commit." >&2
  fi
fi
[ -n "$asked" ] || [ ! -s "$kept/said" ] || cat "$kept/said" >&2
exec python3 "$kept/$copy/tools/p8.py" "$@"
