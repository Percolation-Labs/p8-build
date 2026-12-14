#!/bin/bash
# The acceptance of a release, carried out as a stranger would: a machine that has never seen this repository
# installs once, runs init in an empty folder, and works with what it got. One line for each item: PASS, or
# FAIL with what the user would have seen. A release is done only when every line says PASS. Under each item
# stands what it cost and which commands took the time.
#
#   acceptance.sh <package source> [--keep]
#
# The package source is a folder or an address that holds the tarballs, SHA256SUMS and install.sh:
#   core/ci/release.sh pack dist && core/ci/release.sh sums dist && core/ci/acceptance.sh dist
#   core/ci/acceptance.sh https://github.com/Percolation-Labs/p8-build/releases/download/v0.0.2
#
# Everything happens under one temporary folder: the installed copy in a fresh prefix, two clones that stand
# for two machines, and a bare Git repository as origin. Nothing here reads this repository: after the install
# the only p8 and p8b are the installed ones. Nothing is patched around: an item the tool cannot do FAILS.
# Items 1 to 7 are here. Items 8 to 14 are in acceptance-work.sh, read at the end.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
[ $# -ge 1 ] || { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
src="$1"; keep="${2:-}"
[ -d "$src" ] && src="file://$(cd "$src" && pwd)"
T="$(mktemp -d)"; [ "$keep" = "--keep" ] || trap 'rm -rf "$T"' EXIT
unset P8_OFFLINE P8_VERSION P8_PREFIX P8_RELEASE_URL P8_RELEASES P8_RELEASE_REPO PYTHONPATH GITHUB_STEP_SUMMARY
command -v p8 >/dev/null 2>&1 || command -v p8b >/dev/null 2>&1 && { echo "acceptance: this machine already has p8 on its PATH. Run it where it has never been installed."; exit 2; }
export HOME="$T/home" TMPDIR="$T/tmp" PATH="$T/prefix/bin:$PATH"
mkdir -p "$HOME" "$TMPDIR" "$T/dl"; cd "$T"
git config --global user.name stranger; git config --global user.email stranger@example.com
git config --global init.defaultBranch main; git config --global advice.detachedHead false
a="$T/one/shop"; b="$T/two/shop"; host="$T/host"; failed=0; bad=""; o=""; rc=0

# One item, its failures, and its line. `r` runs a command and keeps what it printed and how it ended.
no() { bad="${bad:+$bad; }$1"; }
line() { if [ -z "$bad" ]; then echo "PASS $1. $2"; else echo "FAIL $1. $2: $bad"; failed=$((failed + 1)); fi; bad=""; cost "$1"; }
r() { note "$*"; { time { o="$("$@" 2>&1)"; rc=$?; }; } 2>> "$T/spent"; }
both() { timed A p8 sync; timed B p8 sync; timed A p8 sync; }   # each machine shares its record and takes the other's
A() { (cd "$a" && "$@"); }
B() { (cd "$b" && "$@"); }
said() { echo "$o" | grep -v '^ ' | tail -1; }                      # the last thing the tool told the user
want() { [ "$rc" -eq 0 ] || no "$1: $(said)"; }                    # the command should have worked
refused() { [ "$rc" -ne 0 ] || no "$1"; }                          # the command should have been refused
has() { echo "$o" | grep -q -- "$1" || no "$2"; }
now() { python3 -c 'import time; print(time.time())'; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d" " -f1; else shasum -a 256 "$1" | cut -d" " -f1; fi; }
# An agent edits a copy and puts it. copy <machine> <card> <agent> <path>: open the file and say where its copy is.
# put <machine> <card> <agent>: bring every finished copy of the card into the shared folder.
copy() { "$1" p8 open "$2" "$4" --agent "$3" 2>/dev/null | sed -n '1s|^[^/]*/|/|p'; }
put() { r "$1" p8 put "$2" --agent "$3"; want "$3 could not put the files of $2"; }
since() { echo "$1 $(now)" | awk '{ printf "%.1f", $2 - $1 }'; }
py() { printf '"""%s"""\n' "$1"; shift; printf '%s\n' "$@"; }      # a small Python file: its docstring, then its lines

# What an item cost: everything since the item before. The shell clocks each command of `r` and `timed` itself and
# adds up the processor time of all it started, so nothing more is run for a command and little for an item.
TIMEFORMAT=%R; LC_NUMERIC=C; wall="$(now)"; began="$wall"; cpu=0
note() { local first="${1%%$'\n'*}"; printf '%s\t' "${first:0:200}" >> "$T/spent"; }
timed() { note "$*"; { time "$@" >/dev/null 2>&1; } 2>> "$T/spent"; }
cost() {
  times > "$T/times"; local t="$(now)" c="$(tail -1 "$T/times" | tr 'ms' '  ' | awk '{ print $1 * 60 + $2 + $3 * 60 + $4 }')"
  echo "$wall $t $cpu $c" | awk '{ printf "     %s cost %.1fs, with %.1fs of processor time", item, $2 - $1, $4 - $3 }' item="$1"
  awk -F '\t' "$by_command" "$T/spent" | sort -rn | awk -F '\t' -v all="$(echo "$wall $t" | awk '{ print $2 - $1 }')" \
    'NR <= 3 { printf "%s %s", (NR > 1 ? "," : ":"), $2; all -= $1 } END { if (NR) printf ", the rest %.1fs", all; print "" }'
  : > "$T/spent"; wall="$t"; cpu="$c"
}
# One line for each kind of command, such as p8 commit: its seconds, then what is shown.
by_command='{ n = split($1, part, " && "); name = ""
  for (i = 1; i <= n; i++) { sub(/^([ABFR]|sh -c) /, "", part[i]); split(part[i], w, " "); if (w[1] == "cd") continue
    said = w[1]; if (said ~ /^p8b?$/) said = said " " w[2]; if (said == "env") said = "install.sh"
    name = name (name == "" ? "" : " and ") said }
  secs[name] += $2; runs[name]++ }
  END { for (name in secs) if (secs[name] >= 0.05) printf "%.3f\t%s %.1fs%s\n", secs[name], name, secs[name], (runs[name] > 1 ? " in " runs[name] " runs" : "") }'

# 1. Install with one command, checked against its sha256. A corrupted download installs nothing.
T0="$(now)"
for f in SHA256SUMS install.sh; do curl -fsSL -o "$T/dl/$f" "$src/$f" || no "the release has no $f at $src"; done
name="p8-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m).tar.gz"
[ "$(sha256 "$T/dl/install.sh")" = "$(awk '$2 == "install.sh" { print $1 }' "$T/dl/SHA256SUMS")" ] || no "install.sh does not match its line in SHA256SUMS"
r env P8_RELEASE_URL="$src" sh "$T/dl/install.sh" --prefix "$T/prefix"
want "the install stopped"; has "matches its sha256" "the install did not say the download matched its sha256"
[ "$(command -v p8)" = "$T/prefix/bin/p8" ] && [ "$(command -v p8b)" = "$T/prefix/bin/p8b" ] || no "p8 and p8b are not in the prefix"
[ -x "$T/prefix/bin/p8" ] && [ -x "$T/prefix/bin/p8b" ] || { line 1 "install"; echo "acceptance: nothing was installed, so no other item can be carried out"; exit 1; }
r p8 --help; want "the first command after the install, p8 --help in the home folder, fails"; r p8b --help; want "p8b --help fails"

# 14, measured now and printed last: from the start of the install to the first green build, in an empty folder.
mkdir "$T/first"; r sh -c "cd '$T/first' && p8 init . --package myapp --modules store,orders && p8b build"
first_rc=$rc; first_said="$(said)"; first_secs="$(since "$T0")"

mkdir -p "$T/hub"; curl -fsSL -o "$T/hub/$name" "$src/$name" || no "the release has no $name at $src"
mkdir -p "$T/bad" && cp "$T/dl/SHA256SUMS" "$T/hub/$name" "$T/bad/" && echo corrupted >> "$T/bad/$name"
r env P8_RELEASE_URL="file://$T/bad" sh "$T/dl/install.sh" --prefix "$T/prefix-bad"
refused "a corrupted download was installed without a word"
[ -z "$(find "$T/prefix-bad" -type f 2>/dev/null)" ] || no "a corrupted download left files in the prefix"

# The front door, the command the instructions give: no version named. The script reads from a Git repository
# which releases were accepted, and installs the newest of those: never one that is only published, and nothing
# when none is. The repository and the downloads are folders here, because nothing in the acceptance reaches a host.
v="$(tar -tzf "$T/hub/$name" | sed -n '1s|^p8-\([0-9.]*\)/.*|\1|p')"
mkdir -p "$T/hub/download/v$v" && mv "$T/hub/$name" "$T/hub/download/v$v/" \
  && cp "$T/dl/SHA256SUMS" "$T/dl/install.sh" "$T/hub/download/v$v/"
marks="$T/marks"; git init -q "$marks"; git -C "$marks" commit -q --allow-empty -m "released"
git -C "$marks" tag "v$v"; git -C "$marks" tag v999.0.0
door() { r env P8_RELEASES="file://$T/hub" P8_RELEASE_REPO="file://$marks" sh "$T/dl/install.sh" --prefix "$T/bare"; }
door; refused "an install with no version named took a release nobody accepted"
has "marks no release as accepted" "with no release accepted the install did not say so: $(said)"
git -C "$marks" tag accepted/v0.0.0; git -C "$marks" tag "accepted/v$v"; door
want "install.sh with no version named, the way the instructions say to run it, stopped"
has "the newest accepted release is $v" "an install with no version named did not say which release it found: $(said)"
[ "$(cat "$T/bare/libexec/p8/VERSION" 2>/dev/null)" = "$v" ] \
  || no "an install with no version named put '$(cat "$T/bare/libexec/p8/VERSION" 2>/dev/null)' in the prefix, not $v"
line 1 "one command installs p8 and p8b with no version named, the download is checked against its sha256, and a corrupted one installs nothing"

# 2. p8 init in an empty folder gives everything this project runs on, with our defaults.
mkdir -p "$a"; r A p8 init . --package shop --modules store,orders,money; want "p8 init stopped"
[ -f "$a/.p8/schematic.json" ] || no "no .p8/schematic.json"
r A p8 board; for c in store orders money; do has "^$c  *open" "the board has no open card $c from the schematic"; done
A git add -A >/dev/null 2>&1; A git commit -qm "design: the schematic, the contracts and the settings of shop" >/dev/null 2>&1
design="$(A git rev-parse HEAD)"; holes=""; for f in $(A git ls-files); do r A p8 who "$f"; echo "$o" | grep -q ': module [a-z]' || holes="$holes $f"; done
[ -z "$holes" ] || no "files in no module:$holes"
grep -v '"about"' "$a/.p8/schematic.json" | grep -q '[*]' && no "the schematic holds a pattern"
r A p8 check; want "p8 check fails on a new project"
r A p8 settings; missing=""
while read -r key value; do
  echo "$o" | grep -qx -- "$key = $value" || missing="$missing $key=$value"
done <<'DEFAULTS'
delivery.pull_requests true
delivery.merge "rebase"
testing.mode "after-interfaces"
testing.cap_per_surface 6
testing.local_budget_secs 60
verify.on_commit true
quality.typed true
quality.max_function_lines 40
quality.max_branches 10
quality.max_file_lines 300
verification.agent true
flow.card_minutes 10
process.max_rules 25
process.max_skills 12
process.max_skill_lines 60
DEFAULTS
[ -z "$missing" ] || no "p8 settings does not show our defaults and caps:$missing"
python3 -c "import json,sys; sys.exit(not json.load(open('$a/.p8/rules.json'))['rules'])" 2>/dev/null || no "no rules: .p8/rules.json is missing or empty"
diff -rq "$T/prefix/libexec/p8/skills" "$a/.p8/skills" >/dev/null 2>&1 || no "the skills in .p8/skills are not the installed ones"
grep -q "Done means" "$a/.p8/contracts/philosophy.md" 2>/dev/null || no "the philosophy is a stub: '$(sed -n 3p "$a/.p8/contracts/philosophy.md" | cut -c1-40)...'"
line 2 "p8 init gives the schematic first, exact jurisdiction, our settings, the caps, the rules, the skills and the philosophy"

# 3. The user changes a setting to their own choice and the tool enforces it. A refused value changes nothing.
r A p8 set quality.max_function_lines 5; want "p8 set stopped"
mkdir -p "$a/shop/store/_impl"
py "Trial." "def build() -> int:" "    total = 0" "    total += 1" "    total += 2" "    total += 3" "    total += 4" "    return total" > "$a/shop/store/_impl/__init__.py"
r A p8 check; refused "a function of seven lines passes p8 check after the user set quality.max_function_lines to 5"
before="$(cksum < "$a/.p8/config.json")"
r A p8 set quality.max_function_lines many; refused "p8 set took 'many' as a number of lines"
r A p8 set delivery.merge squash; refused "p8 set took the merge 'squash'"
[ "$before" = "$(cksum < "$a/.p8/config.json")" ] || no "a refused value changed .p8/config.json"
r A p8 set quality.max_function_lines 40; r A p8 check; want "back at 40 lines the same function still fails"
rm -rf "$a/shop/store/_impl"; A git checkout -q -- .p8/config.json
line 3 "a setting changed by the user is enforced by p8 check, and a refused value changes nothing"

# Origin is a bare Git repository, and the second machine is a clone of it.
git init -q --bare "$T/origin.git"; A git remote add origin "$T/origin.git"; A git push -q origin main 2>/dev/null
A p8 sync >/dev/null 2>&1; mkdir -p "$T/two"; git clone -q "$T/origin.git" "$b"; git clone -q "$T/origin.git" "$host"

# 4. Two agents on two machines claim cards. The second claimer is told who holds the card. Both boards agree.
r A p8 claim store --agent Ada; want "Ada could not claim store"
r B p8 claim store --agent Bob; refused "Bob claimed store on the second machine while Ada holds it"; has "Ada" "the second claimer was not told that Ada holds store: $(said)"
r B p8 claim orders --agent Bob; want "Bob could not claim orders"
both
# The minutes a card is in hand run on between the two prints, so they are left out of the comparison and nothing else is.
shown() { "$1" p8 board 2>&1 | sed -E 's/, [0-9.]+ minutes in hand,/, in hand,/'; }
shown A > "$T/board-a"; shown B > "$T/board-b"
apart="$(diff "$T/board-a" "$T/board-b")" || no "the two machines show different boards: $(echo "$apart" | grep '^[<>]' | head -4 | tr '\n' ' ')"
r B p8 board; has "^store  *doing  *Ada" "the second machine does not show store with Ada"; has "^orders  *doing  *Bob" "the board does not show orders with Bob"
line 4 "two machines claim cards, the second claimer of a card is told who holds it, and both boards agree"

# 5. A commit that cannot stand leaves nothing committed, HEAD where it was and the agent's work as they left
#    it. Both halves are carried out, because they are two promises: a fault that needs no build is refused
#    before anything is written, and one that only a clean copy of the commit can find is taken back after it.
# What a refused commit must leave, whatever found the fault: <what found it> <the agent's file> <text still in it>.
left_alone() {
  [ "$head" = "$(A git rev-parse HEAD)" ] || no "$1: the trunk kept a commit that cannot stand"
  [ -z "$(A git diff --cached --name-only)" ] || no "$1: files were left staged in the shared folder"
  grep -q "$3" "$a/$2" || no "$1: the agent's own work was changed under them"
}
py "The store." "def build() -> int:" "    return 1" > "$(copy A store Ada shop/store/_impl/__init__.py)"
put A store Ada
r A p8 commit store --agent Ada -m "store: build answers one" --clauses STO-0; want "a commit inside the box was refused"
r A git log -1 --format=%B; has "^Card: store" "the commit does not name its card"; has "^Agent: Ada" "the commit does not name its agent"

# The half that needs no build: a file outside the surface, which the check sees by reading the schematic.
head="$(A git rev-parse HEAD)"
echo "# Ada was here" >> "$a/shop/app.py"; echo "# a second line" >> "$(copy A store Ada shop/store/_impl/__init__.py)"; put A store Ada
r A p8 commit store --agent Ada -m "store: a second line"; has "shop/app.py" "the tool said nothing about shop/app.py, outside the box"
A git log --format= --name-only "$design..HEAD" | grep -q '^shop/app.py$' && no "shop/app.py, outside Ada's box, was committed"
left_alone "a file outside the surface" shop/store/_impl/__init__.py "a second line"
A git checkout -q -- shop/app.py; r A p8 commit store --agent Ada -m "store: a second line"; want "the commit was refused after the outside file was put back"

# The half only a clean copy can find: the store reads a file that is in the folder and in no module, so no
# commit carries it. Nothing in the code or the schematic says so, and the tests pass where the file is.
head="$(A git rev-parse HEAD)"
mkdir -p "$a/data"; echo 2 > "$a/data/count.txt"
py "The store." "def build() -> int:" '    with open("data/count.txt") as f:' "        return int(f.read())" > "$(copy A store Ada shop/store/_impl/__init__.py)"
py "Tests of the store." "from tests.util import real" "" "" "def test_store_counts_what_the_project_holds() -> None:" '    """STO-0: store exposes build()."""' '    assert real("store")() == 2' > "$(copy A store Ada tests/store/test_count.py)"
put A store Ada
r A p8 test store --agent Ada; want "the store does not pass in the shared folder, so a clean copy would prove nothing"
r A p8 commit store --agent Ada -m "store: the count comes from a file of the project" --clauses STO-0 --leave-unowned
has "not verified" "the tool did not say the committed work was not verified: $(said)"
left_alone "a fault only a clean copy can find" shop/store/_impl/__init__.py "data/count.txt"
A p8 drop store shop/store/_impl/__init__.py tests/store/test_count.py --agent Ada >/dev/null 2>&1   # the refused commit left them open
rm -rf "$a/data" "$a/tests/store/test_count.py"; A git reset -q; A git checkout -q -- shop/store/_impl/__init__.py
line 5 "a commit inside the surface stands, and one that cannot stand leaves nothing committed, HEAD where it was and the work intact, whether the fault needed a build to find or not"

# 6. A message said on one machine is heard on the other. A need is listed by file, taken, opens a card, and an Answers commit closes it.
r A p8 say note --agent Ada --to Bob --text "the store answers one now"; want "p8 say stopped"
both; r B p8 hear --to Bob --last 5; has "the store answers one now" "Bob did not hear on the second machine what Ada said on the first"
r B p8 need shop/store/interface.py --agent Bob --why "orders needs the store to count its items"; want "p8 need stopped"
both; r A p8 needs
has "^shop/store/interface.py:" "the need is not listed under its file on the other machine"; has "orders needs the store to count its items" "the need's reason is not shown"
r A p8 take shop/store/interface.py --agent Dex; want "p8 take stopped"
card="$(echo "$o" | sed -n 's/^opened card \([^ ]*\) .*/\1/p')"; [ -n "$card" ] || { no "taking the needs opened no card: $(said)"; card=needs-contracts; }
both; r B p8 board; has "^$card " "the card opened for the need is not on the other machine's board"
r A p8 claim "$card" --agent Dex; want "Dex could not claim the card $card"
py "Contract for Store. The design stage writes this file. Agents read it and never change it." "from typing import Protocol" "" "" \
  "class Store(Protocol):" '    """What the store offers."""' "" "    def count(self) -> int:" '        """How many items are held."""' "        ..." > "$(copy A "$card" Dex shop/store/interface.py)"
put A "$card" Dex
r A p8 commit "$card" --agent Dex -m "contracts: the store counts its items

Clause: STO-1: count answers the number of items held
Answers: Bob: orders needs the store to count its items: taken in"; want "the Answers commit was refused"
r A p8 needs --all; has "answered" "the Answers commit did not close the need: $(echo "$o" | sed -n 2p)"
r A p8 needs; has "no unclaimed needs" "a need is still listed as unclaimed after it was answered"
line 6 "a message crosses machines, and a need is listed by file on the other machine, taken, put on a new card and closed by an Answers commit"

# 7. A progress flash is visible from the other machine, and a flash from one project or agent removes no other.
steps() { "$1" p8 export-board 2>/dev/null | python3 -c "import json,sys; print(' '.join('%s=%s' % (c['id'], (c['progress'] or {}).get('step')) for c in json.load(sys.stdin)['cards']))"; }
r B p8 progress orders --agent Bob --step 2 --of 5 --note "reading the contract"; want "Bob's flash stopped"
r A p8 progress store --agent Ada --step 1 --of 3 --note "one is answered"; want "Ada's flash stopped"
both
steps A | grep -q "orders=2" || no "the first machine does not show Bob's flash, step 2 of orders ($(steps A))"
steps B | grep -q "store=1" || no "after p8 sync the second machine does not show Ada's flash, step 1 of store ($(steps B))"
git clone -q "$T/origin.git" "$T/three"                             # a second project in the same repository, on a third machine
r sh -c "cd '$T/three' && p8 init side --package side --modules x && cd side && p8 claim x --agent Cy && p8 progress x --agent Cy --step 1 --of 2 --note here"
want "a flash from a second project stopped"
r A p8 progress store --agent Ada --step 2 --of 3 --note "two"
flashes="$(A git fetch -q origin p8-now 2>/dev/null; A git ls-tree -r --full-tree --name-only FETCH_HEAD 2>/dev/null | tr '\n' ' ')"
for f in shop/Ada.json shop/Bob.json side/Cy.json; do case " $flashes" in *" $f "*) ;; *) no "the signal on origin lost $f (it holds: $flashes)" ;; esac; done
[ "$(A git rev-list --count FETCH_HEAD 2>/dev/null)" = 1 ] || no "the signal branch keeps history"
line 7 "a progress flash is seen from the other machine, and a flash from one project or agent removes no other"

. "$here/acceptance-work.sh"
