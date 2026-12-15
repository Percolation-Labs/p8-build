# Items 8 to 14 of the acceptance: the work of a team on the installed tool. Read by acceptance.sh, which
# gives it the two machines ($a, $b), the bare origin, the clone that lands pull requests ($host) and the
# helpers. It is never run alone.

# A pull request lands by plain Git: its branch is replayed on main and main is pushed. No host is asked.
land() { (cd "$host" && git fetch -q origin && git checkout -q -B landing "origin/pr/$1" && git rebase -q origin/main && git push -q origin HEAD:main) >/dev/null 2>&1 || no "plain Git could not rebase pr/$1 onto main"; }
# deliver <machine> <branch> <decision> <agent>: verify, push the branch with its decision, land it, follow.
deliver() {
  printf '## Context\nThe work on %s is ready.\n## Decision\n%s.\n## Consequences\nThe boxes named in the commits.\n## Alternatives rejected\nA push straight to main.\n' "$2" "$3" > "$T/adr.md"
  r "$1" p8 verify --agent "$4"; want "p8 verify fails before delivering $2"
  r "$1" p8 pr "$2" --title "ADR: $3" --body "$T/adr.md"; want "p8 pr $2 stopped"
  land "$2"; follow "$1" "the workspace that delivered $2 cannot follow main"
}
# follow <machine> <what failed>: p8 follow, and where the tool cannot, what a person is left with: Git by hand.
follow() { r "$1" p8 follow; [ "$rc" -eq 0 ] && return; no "$2: $(said) (carried on by hand with git pull --rebase)"; "$1" git pull -q --rebase --autostash origin main >/dev/null 2>&1; }
R() { (cd "$T/runner" && "$@"); }
ms() { echo "$1 $2" | awk '{ printf "%.2f", $2 - $1 }'; }

# 8. Two agents need the same utility, a holder publishes one contract answering both, and both pass against it.
r A p8 need shop/money/interface.py --agent Ada --why "store needs the sum of two amounts"; want "Ada's need stopped"
r B p8 need shop/money/interface.py --agent Bob --why "orders needs to add one amount to another"; want "Bob's need stopped"
both; r A p8 needs
[ "$(echo "$o" | grep -c '^shop/money/interface.py:')" = 1 ] || no "the two needs are not listed together under the one file"
has "Ada at" "Ada's need is not listed"; has "Bob at" "Bob's need from the other machine is not listed"
r A p8 needs --take shop/money/interface.py --agent Dex; want "p8 needs --take stopped"
r A p8 claim "$card" --module project --agent Dex --why "the arrows from store and from orders to money"; want "Dex could not take the schematic to draw the arrows"
py "Contract for Money. The design stage writes this file. Agents read it and never change it." "from typing import Protocol" "" "" \
  "class Money(Protocol):" '    """Sums of amounts, for every module that needs one."""' "" "    def add(self, a: int, b: int) -> int:" '        """The sum of two amounts."""' "        ..." > "$(copy A "$card" Dex shop/money/interface.py)"
py "A fake Money, written from the contract." "class FakeMoney:" '    """Adds in memory."""' "" "    def add(self, a: int, b: int) -> int:" '        """The sum of two amounts."""' "        return a + b" > "$(copy A "$card" Dex fakes/money.py)"
python3 - "$(copy A "$card" Dex .p8/schematic.json)" <<'ARROWS'
import json, sys
s = json.load(open(sys.argv[1]))
s["arrows"] += [["store", "money"], ["orders", "money"]]
json.dump(s, open(sys.argv[1], "w"), indent=2)
ARROWS
put A "$card" Dex
r A p8 commit "$card" --agent Dex -m "contracts: money adds two amounts, for store and for orders

One operation serves both needs. Store and orders may import the interface of money.

Clause: MON-1: add answers the sum of two amounts
Clause: ORD-1: total answers the sum of two amounts, through money
Answers: Ada: store needs the sum of two amounts: taken in
Answers: Bob: orders needs to add one amount to another: taken in"; want "the commit that publishes the one contract was refused"
r A p8 needs --all; [ "$(echo "$o" | grep -c answered)" = 3 ] || no "the contract's commit did not answer both needs: $(echo "$o" | grep -c answered) of 3 answered"
deliver A money-contract "money adds two amounts for every module" Dex
follow B "the second machine cannot follow the contract that landed on main"
[ -f "$b/fakes/money.py" ] || no "the published contract did not reach the second machine"
both; r B p8 needs --all
[ "$(echo "$o" | grep -c answered)" = 3 ] || no "Bob's machine does not show his needs as answered after the contract landed ($(echo "$o" | grep -c answered) of 3)"
py "The store." "from shop.money.interface import Money" "" "" "class Store:" '    """Counts its items through money."""' "" "    def __init__(self, money: Money) -> None:" "        self._money = money" "" \
  "    def count(self) -> int:" '        """How many items are held."""' "        return self._money.add(1, 1)" "" "" "def build(money: Money) -> Store:" '    """The store, given the money it adds with."""' "    return Store(money)" > "$(copy A store Ada shop/store/_impl/__init__.py)"
py "Tests of the store." "from fakes.money import FakeMoney" "from tests.util import real" "" "" "def test_store_counts_through_money() -> None:" '    """STO-1: count answers the number of items held."""' '    assert real("store")(FakeMoney()).count() == 2' > "$(copy A store Ada tests/store/test_store.py)"
put A store Ada
r A p8 commit store --agent Ada -m "store: count adds through money" --clauses STO-1; want "Ada's commit against the contract was refused"
r A p8 test store --agent Ada; want "store does not pass against the money contract"; has "passed" "store's tests did not run"
py "Orders." "from shop.money.interface import Money" "" "" "class Orders:" '    """Totals through money."""' "" "    def __init__(self, money: Money) -> None:" "        self._money = money" "" \
  "    def total(self, a: int, b: int) -> int:" '        """The sum of two amounts."""' "        return self._money.add(a, b)" "" "" "def build(money: Money) -> Orders:" '    """Orders, given the money it adds with."""' "    return Orders(money)" > "$(copy B orders Bob shop/orders/_impl/__init__.py)"
py "Tests of orders." "from fakes.money import FakeMoney" "from tests.util import real" "" "" "def test_orders_total_through_money() -> None:" '    """ORD-1: total answers the sum of two amounts, through money."""' '    assert real("orders")(FakeMoney()).total(2, 3) == 5' > "$(copy B orders Bob tests/orders/test_orders.py)"
put B orders Bob
r B p8 commit orders --agent Bob -m "orders: total adds through money" --clauses ORD-1; want "Bob's commit against the contract was refused"
r B p8 test orders --agent Bob; want "orders does not pass against the money contract"; has "passed" "orders' tests did not run"
line 8 "two agents need one utility, a holder publishes one contract that answers both, and both pass against it"

# 9. Delivery through a pull-request branch that carries the decision in its last commit, landed by plain Git rebase, and the workspace follows.
deliver B orders-total "orders totals through money" Bob
r git -C "$host" log -1 --format=%B origin/pr/orders-total
has "^Decision: orders totals through money" "the last commit of the branch does not carry the decision"
for s in Context Decision Consequences "Alternatives rejected"; do has "^## $s" "the decision in the commit has no section $s"; done
[ -z "$(git -C "$host" rev-list --merges origin/main)" ] || no "main is not one line of history"
r git -C "$host" log -1 --format=%B origin/main; has "^Decision: " "the decision did not survive the rebase"; has "^Clauses: ORD-1" "the clauses did not survive the rebase"
[ "$(B git rev-parse HEAD)" = "$(git -C "$host" rev-parse origin/main)" ] || no "after p8 follow the delivering workspace is not at main"
[ -z "$(B git status --porcelain)" ] || no "p8 follow left changed files in the delivering workspace"
follow A "the first machine, which holds Ada's commit not yet delivered, cannot follow main after Bob's work landed"
A git merge-base --is-ancestor origin/main HEAD 2>/dev/null || no "the first machine does not hold main"
line 9 "a pull-request branch carries the decision in its last commit, lands by plain Git rebase, and both workspaces follow"

# 10. p8b build passes and gives a page that opens with the right board and schematic, its clauses read from Git history.
both; r B p8b build; want "p8b build fails on the delivered work: $(echo "$o" | grep FAIL | head -1)"
page() { grep -qs '"MON-1"' "$b/.p8/site/data.json" || no "the page $1 has no clause MON-1"; }
page "of the build"
modules="$(python3 -c "import json; print(len(json.load(open('$b/.p8/schematic.json'))['modules']))")"
cards="$(B p8 status --cards --all 2>/dev/null | grep -cE '^[a-z0-9-]+ +(open  |doing |done  )')"  # the card column, never "0 open cards"
cat > "$T/page.js" <<'PAGE'
const { chromium } = require('playwright');
(async () => {
  const errors = [];
  const browser = await chromium.launch();
  const page = await browser.newPage();
  page.on('console', m => { if (m.type() === 'error') errors.push(m.text()); });
  page.on('pageerror', e => errors.push(String(e)));
  await page.goto('file://' + process.argv[2]);
  await page.waitForTimeout(1500);
  const seen = await page.evaluate(() => ({
    title: (document.getElementById('title') || {}).textContent,
    boxes: document.querySelectorAll('#drawing [data-kind="box"]').length,
    cards: new Set([...document.querySelectorAll('[data-card]')].map(e => e.getAttribute('data-card'))).size }));
  console.log('title=' + seen.title + ' boxes=' + seen.boxes + ' cards=' + seen.cards + ' errors=' + errors.length + ' ' + errors.slice(0, 1).join(''));
  await browser.close();
})().catch(e => { console.log('the page could not be opened: ' + String(e).split('\n')[0]); });
PAGE
r node "$T/page.js" "$b/.p8/site/index.html"
has "title=shop " "the page does not open on this project: $o"; has " errors=0" "the page has console errors: $o"
has " boxes=$modules " "the page draws $(echo "$o" | sed -n 's/.* boxes=\([0-9]*\) .*/\1/p') modules and the schematic has $modules"
has " cards=$cards " "the page shows $(echo "$o" | sed -n 's/.* cards=\([0-9]*\) .*/\1/p') cards and the board has $cards"
rm -rf "$b/.p8/site"; r B p8b site; want "p8b site stopped"; page "rebuilt from nothing but Git history"
B git log --format=%B | grep -q "^Decision: orders totals through money" || no "the history has no decision 'orders totals through money'"
echo "# built once" >> "$(copy B orders Bob shop/orders/_impl/__init__.py)"; put B orders Bob
r B p8 commit orders --agent Bob -m "orders: a note after the build" --leave-unowned; want "Bob's commit after the build was refused"
# The same in the new project of item 14, where the build ran before anything else and nobody holds the settings.
F() { (cd "$T/first" && "$@"); }
F git add -A >/dev/null 2>&1; F git commit -qm "design: the schematic and the contracts of first" >/dev/null 2>&1
[ -z "$(F git ls-files .p8/site)" ] || no "the design commit of a new project took in the build's output, $(F git ls-files .p8/site | wc -l) files under .p8/site that init's .gitignore does not name"
timed F p8 claim store --agent Ann
py "The store." "def build() -> int:" "    return 1" > "$(copy F store Ann myapp/store/_impl/__init__.py)"; put F store Ann
r F p8b build; want "the second build of a new project fails"
r F p8 commit store --agent Ann -m "store: build answers one" --clauses STO-0
want "after p8b build a plain p8 commit in a new project is refused over the build's own output ($(echo "$o" | head -1))"
line 10 "p8b build passes, the page is rebuilt from Git history and opens with the right cards and modules and no console errors, and work goes on after it"

# 11. A planted break is traced by the trunk build to the commit, the card and the agent.
deliver B orders-note "orders keeps a note" Bob
git clone -q "$T/origin.git" "$T/runner"; timed R p8 sync          # the one build of the trunk, on its own machine
r R p8b build; want "the trunk build fails before any break was planted"; r R p8b mark; want "p8b mark stopped"
change() { python3 -c "import sys; p = sys.argv[1]; was = open(p).read(); open(p, 'w').write(was.replace(sys.argv[2], sys.argv[3]))" "$(copy B orders Bob shop/orders/_impl/__init__.py)" "$1" "$2"; put B orders Bob; }
change "add(a, b)" "add(a, b) - 1"
r B p8 commit orders --agent Bob -m "orders: total takes one off" --no-verify --leave-unowned; want "the break could not be planted"
echo "# and a harmless line" >> "$(copy B orders Bob shop/orders/_impl/__init__.py)"; put B orders Bob
r B p8 commit orders --agent Bob -m "orders: a harmless line" --no-verify --leave-unowned; want "the commit after the break was refused"
r B p8 pr orders-break --title "ADR: orders takes one off" --body "$T/adr.md"; refused "p8 pr delivered work that was never verified"
B git push -q origin HEAD:refs/heads/pr/orders-break >/dev/null 2>&1; land orders-break; timed B p8 follow   # so the break is pushed by hand
R git pull -q --ff-only >/dev/null 2>&1; timed R p8 sync; r R p8b build; refused "the trunk build is green over a planted break"
sha="$(R git log -1 --format=%H --grep "total takes one off" | cut -c1-8)"; o="$(echo "$o" | grep '^trunk')"
has "broken by $sha" "the trunk build did not name the commit $sha: $o"; has "Card: orders" "the trace does not name the card"; has "Agent: Bob" "the trace does not name the agent"
change "add(a, b) - 1" "add(a, b)"
r B p8 commit orders --agent Bob -m "orders: total is the sum again" --clauses ORD-1 --leave-unowned; want "the repair was refused"
deliver B orders-repair "orders totals the sum again" Bob
R git pull -q --ff-only >/dev/null 2>&1; r R p8b build; want "the trunk build is still red after the repair"
line 11 "a planted break is traced by the trunk build to the commit, the card and the agent"

# 12. Caps and rules hold from the first commit: a seventh gating test on a surface and a file over the line cap are refused by the check.
# over <file> <what it is>: the agent commits it through the tool. The commit must not stand, and both checks must refuse it.
over() {
  head="$(B git rev-parse HEAD)"; B p8 open orders "$1" --agent Bob >/dev/null 2>&1   # as it stands, so only the cap can refuse it
  r B p8 commit orders --agent Bob -m "orders: $2" --leave-unowned
  [ "$head" = "$(B git rev-parse HEAD)" ] || no "p8 commit kept $2"
  r B p8 check; refused "p8 check passes $2"; r B p8b check; refused "p8b check, the gate of the build, passes $2"
  B p8 open orders "$1" --agent Bob --close >/dev/null 2>&1; rm -f "$b/$1"; B git reset -q
  [ "$head" = "$(B git rev-parse HEAD)" ] || B p8 commit orders --agent Bob -m "orders: without $2" --leave-unowned >/dev/null 2>&1
}
{ echo '"""Seven gating tests on one surface."""'; for i in 1 2 3 4 5 6 7; do printf '\n\ndef test_gate_%s() -> None:\n    """ORD-1: gate %s."""\n    assert True\n' "$i" "$i"; done; } > "$b/tests/orders/test_gates.py"
over tests/orders/test_gates.py "seven gating tests in tests/orders, over the cap of 6"
{ echo '"""A file over the line cap."""'; for i in $(seq 1 300); do echo "N$i: int = $i"; done; } > "$b/shop/orders/_impl/long.py"
over shop/orders/_impl/long.py "a source file of 301 lines, over the cap of 300"
line 12 "a seventh gating test on a surface and a file over the line cap are both refused by the check"

# 13. Aging: after 50 further small commits by alternating agents, local verification is still inside the 60 second budget.
r B p8 claim money --agent Eve; want "Eve could not claim money"
py "Notes of money." > "$(copy B money Eve shop/money/_impl/notes.py)"; py "Notes of orders." > "$(copy B orders Bob shop/orders/_impl/notes.py)"
refusals=0; first=""; last=""
for i in $(seq 1 50); do
  if [ $((i % 2)) -eq 1 ]; then who=Bob; mod=orders; else who=Eve; mod=money; fi
  echo "NOTE_$i: int = $i" >> "$(copy B "$mod" "$who" "shop/$mod/_impl/notes.py")"; put B "$mod" "$who"; t="$(now)"
  r B p8 commit "$mod" --agent "$who" -m "$mod: note $i is kept" --leave-unowned; [ "$rc" -eq 0 ] || { refusals=$((refusals + 1)); why="$(said)"; }
  [ "$i" -eq 1 ] && first="$(ms "$t" "$(now)")"; [ "$i" -eq 50 ] && last="$(ms "$t" "$(now)")"
done
[ "$refusals" -eq 0 ] || no "$refusals of the 50 commits were refused: $why"
t="$(now)"; r B p8 verify --agent Bob; took="$(ms "$t" "$(now)")"; want "p8 verify fails after the 50 commits"
[ "$(echo "$took" | cut -d. -f1)" -lt 60 ] || no "local verification took ${took}s, over the budget of 60s"
line 13 "after 50 more commits by alternating agents local verification is inside 60s (commit 1 took ${first}s, commit 50 took ${last}s, p8 verify ${took}s)"

# 14. From the install to the first green build.
[ "$first_rc" -eq 0 ] || no "the first build of a new project is not green: $first_said"
line 14 "from the install to the first green build of a new project: ${first_secs}s"

echo "acceptance: $((14 - failed)) of 14 pass against $src"
wall="$began"; cpu=0; : > "$T/spent"; cost "all of it"
[ "$failed" -eq 0 ]
