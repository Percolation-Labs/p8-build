#!/bin/sh
# The install smoke a push owes: the packed tool is installed as a user installs it and does the first things a
# user does, in seconds. The full acceptance (acceptance.sh, fourteen items, minutes) runs on the trunk build and
# before a release, not on a push.
#
#   smoke.sh <package source>
#
# The package source holds the tarballs, SHA256SUMS and install.sh, as `release.sh pack` and `sums` leave them.
# It installs into a fresh prefix, runs p8 init in an empty folder, claims one card, and says one message with
# options before its words under every python3.N from 3.10 on that this machine has, because the tool says it runs
# on 3.10 and up and an argparse of one version read words that another refused. Each step prints PASS or FAIL
# with what the user would have seen, and the script fails if any step did.
set -u
[ $# -eq 1 ] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
src="$1"; [ -d "$src" ] && src="file://$(cd "$src" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
unset P8_VERSION P8_PREFIX P8_RELEASES P8_RELEASE_REPO PYTHONPATH
export HOME="$T/home" PATH="$T/prefix/bin:$PATH" P8_OFFLINE=1
mkdir -p "$HOME" "$T/dl" "$T/shop"
git config --global user.name stranger; git config --global user.email stranger@example.com
git config --global init.defaultBranch main
failed=0
step() { if [ "$1" -eq 0 ]; then echo "PASS $2"; else echo "FAIL $2: $(echo "$3" | grep -v '^ ' | tail -1)"; failed=1; fi; }

for f in SHA256SUMS install.sh; do curl -fsSL -o "$T/dl/$f" "$src/$f" || { echo "FAIL the package has no $f at $src"; exit 1; }; done
o="$(P8_RELEASE_URL="$src" sh "$T/dl/install.sh" --prefix "$T/prefix" 2>&1)"; rc=$?
[ -x "$T/prefix/bin/p8" ] && [ -x "$T/prefix/bin/p8b" ] || rc=1
step $rc "install into a fresh prefix" "$o"
[ $rc -eq 0 ] || exit 1
tool="$T/prefix/libexec/p8/tools/p8.py"

cd "$T/shop"
o="$(p8 init . --package shop --modules store,orders 2>&1)"; rc=$?
[ $rc -ne 0 ] || { git add -A && git commit -qm "design: shop"; } >/dev/null 2>&1 || rc=1
step $rc "p8 init in an empty folder" "$o"
o="$(p8 claim store --agent Ada 2>&1)"; rc=$?
step $rc "p8 claim, written by the installed p8b with the installed tool as its state writer" "$o"

said=""
for py in python3.10 python3.11 python3.12 python3.13 python3.14 python3; do
  command -v "$py" >/dev/null 2>&1 || continue
  v="$("$py" -V 2>&1)"; case " $said " in *" $v "*) continue ;; esac; said="$said $v"
  o="$("$py" "$tool" say note --agent Ada --to Bob "the words given as they are" 2>&1)"; rc=$?
  step $rc "p8 say with options before its words, on $v" "$o"
done
[ $failed -eq 0 ] && echo "smoke: the installed tool installs, inits, claims and says" || echo "smoke: the installed tool fails as a user would see it"
exit $failed
