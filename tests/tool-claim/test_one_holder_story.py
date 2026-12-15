# covers: tool-claim, cli
"""The story of one holder: a module is in one card's hands, the one escape when its holder stops, a nested project is
its own, and a card closes on a commit."""
import os, subprocess, sys, time

from story_kit import ENV, P8, clock, designed, git, more, p8, put, run, schematic, status

TAKEN = """
import os, sys, time
sys.path.insert(0, %r)
from p8lib.claim import awake
from p8lib.claim.holding import lease_term
from p8lib.claim.parking import taken_over
from p8lib.claim.signs import worked_here
from p8lib.claim.waits import agents
from p8lib.delivery.scratch import space
from p8lib.heliograph import signal
from p8lib.jurisdiction import Hold
later, copy = time.time() + lease_term() * 60 + 60, os.path.join(space("root"), "examples", "README.md")
time.time = lambda: later
with open(os.environ["P8_CLOCK"], "w") as f: f.write("%%.3f" %% later)  # the core reads no time of this Python
def asked(): print(agents()[0]["state"], taken_over("Ada", Hold("store", "root", "Cy", 0.0), later))
asked()  # the machine slept the whole time: the time of day went on and the time awake did not
was_up = awake.uptime(); awake.uptime = lambda: was_up + lease_term() * 60 + 60; os.unlink(awake.KEPT)  # from here on it was awake
os.utime(space("root") + ".json", (0, 0))
for folder, _, names in os.walk(space("root")):
    for name in ["."] + names: os.utime(os.path.join(folder, name), (0, 0))
print((worked_here("root", later) or 0) > 0)
os.utime(copy, (later - 60, later - 60)); asked()
os.utime(copy, (0, 0)); signal("Cy", card="root", step=1, of=2, note="still here"); asked()
signal("Cy", card="another", step=1, of=2, note=""); asked()
""" % os.path.dirname(P8)

EARLIER = ("import os, runpy, sys, time; sys.path.insert(0, %r)\n"
           "from p8lib.gitio import Args; from p8lib.record import read_card; from p8lib.claim.holding import take; from p8lib.sync import sync\n"
           "from p8lib.delivery.scratch import space\n"
           "def tool(*args):\n"
           "    sys.argv = [%r, *args]\n"
           "    try: runpy.run_path(sys.argv[0], run_name='__main__')\n"
           "    except SystemExit as stop:\n"
           "        if stop.code: raise\n"
           "sha, c = read_card('store'); c['owner'], c['status'], c['files'] = 'Ada', 'doing', ['demo/store/_impl/__init__.py']\n"
           "take(Args(card='store', agent='Ada'), c, sha, 'claim', c['surface']); sync()\n"
           "tool('open', 'store', 'demo/store/_impl/words.py', '--agent', 'Ada')\n"
           "with open(os.path.join(space('store'), 'demo', 'store', '_impl', 'words.py'), 'w') as f: f.write('WORDS = 1\\n')\n"
           "tool('put', 'store', '--agent', 'Ada'); tool('commit', 'store', '--agent', 'Ada', '-m', 'store: built')"
           % (os.path.dirname(P8), P8))  # Ada claims, writes through p8 open and p8 put, commits and is verified, then says nothing

CORE = "import sys; sys.path.insert(0, %r); from p8lib.claim.asking import core; print(bool(core()))" % os.path.dirname(P8)


def test_a_module_has_one_holder_so_a_commit_carries_one_agents_work(tmp_path):
    """HOLD-7: a file has one holder at a time: a card claims a module another card works in, and p8 open refuses a file another card has open, saying who holds it.
    With HOLD-2, a nested project's files are never an outer card's, HOLD-3, a card with no commit does not close, and BACK-1,
    the one escape from the rule: a card whose holder gave no sign past the target is handed back and its modules are free,
    which with BACK-2 holds too for one that said what blocks it and then stopped. With HOLD-9, of two clones granted one
    file at once one wins at origin. With LEASE-2,
    a lease runs out on silence alone, and work in the scratch space or a flash is not silence. With LEASE-9, neither is
    the time this machine slept."""
    a = designed(tmp_path, "store,orders")
    shop = os.path.join(a, "examples", "shop")
    p8(a, "init", shop, "--package", "shop", "--modules", "stock")
    schematic(a, lambda s: (s["modules"].append({"id": "examples", "homes": ["examples"], "files": []}),
                            s["cards"].append({"id": "root", "module": "examples", "title": "Everything", "surface": ["examples", "store"]})))
    with open(os.path.join(a, "examples", "README.md"), "w") as f:
        f.write("examples\n")
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "design the shop inside")
    p8(a, "init")
    p8(a, "claim", "root", "--agent", "Cy")
    p8(a, "open", "root", "demo/store/_impl/__init__.py", "--agent", "Cy")
    assert "claimed store" in p8(a, "claim", "store", "--agent", "Ada")  # HOLD-7: the wide card works in the module, and its own card is taken too
    r = run(a, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada")  # but the file Cy has open is Cy's
    assert r.returncode == 3 and "occupied: the file demo/store/_impl/__init__.py is held by Cy on card root" in r.stdout
    p8(a, "park", "store", "--open", "--agent", "Ada", "--why", "Cy has the file")
    r = run(a, "done", "root", "--agent", "Cy")  # HOLD-3: nothing was committed on the card, so there is nothing to close
    assert r.returncode == 1 and "no commit carries 'Card: root'" in r.stderr and "root               doing" in p8(a, "status", "--cards")
    p8(shop, "claim", "stock", "--agent", "Dee")  # HOLD-2: the shop's own card holds the shop's files
    put(shop, "stock", "Dee", more(shop, "tests/stock/__init__.py", "# Dee's work, not committed\n"))
    git(a, "add", "examples/shop/tests/stock/__init__.py")
    put(a, "root", "Cy", more(a, "examples/README.md", "one line\n"))
    assert "inside the nested project examples/shop" in p8(a, "who", "examples/shop/tests/stock/__init__.py")
    assert "1 files" in p8(a, "commit", "root", "--agent", "Cy", "--no-verify", "-m", "examples: one line")
    assert status(a) == "M  examples/shop/tests/stock/__init__.py\n"  # Dee's staged file is still Dee's to commit
    assert "1 files" in p8(shop, "commit", "stock", "--agent", "Dee", "--no-verify", "-m", "stock: Dee's work")
    assert "no commit carries" not in run(a, "done", "root", "--agent", "Cy").stderr  # the card has its commit now
    # BACK-1: while Cy is being heard from, nobody takes its card from it
    r = run(a, "park", "root", "--open", "--agent", "Jun", "--why", "Cy was stopped mid-card")
    assert r.returncode == 1 and "Cy holds root and gave a sign" in r.stderr and "p8 status measures it" in r.stderr
    p8(a, "progress", "root", "--agent", "Cy", "--step", "2", "--of", "5", "--note", "measuring the event log")
    p8(a, "need", "demo/orders/interface.py", "--agent", "Cy", "--why", "a total")  # it says what blocks it, and is not heard from again
    with clock(26.5):
        said = p8(a, "park", "root", "--open", "--agent", "Jun", "--why", "Cy was stopped mid-card")
    assert "root is back on the board: open, with no holder, and the modules examples, store free." in said
    with clock(26 + 11):
        assert "the card root is open and in nobody's hands" in p8(a, "status", "--cards")  # the hand-back is no fault; going unstaffed is
    assert "claimed store" in p8(a, "claim", "store", "--agent", "Ada")  # the stopped card's modules are free at once
    assert "queued behind" not in p8(a, "status", "--cards")  # CUT-8: root shares the module store with Ada's card, and no contract
    p8(a, "park", "store", "--open", "--agent", "Ada", "--why", "Dov takes it from here")  # a holder hands its own card back
    out = p8(a, "claim", "root", "--agent", "Dov")
    assert ("Handed back by Jun: Cy was stopped mid-card. Cy held it and left it at step 2 of 5: measuring the event log, "
            "silent for 26 minutes.") in out
    # LEASE-2: a lease runs out on silence alone, and is taken when the next agent wants the module, never on a timer
    p8(a, "park", "root", "--open", "--agent", "Dov", "--why", "Cy picks it up again")
    p8(a, "claim", "root", "--agent", "Cy"); p8(a, "claim", "store", "--agent", "Ada")
    r = run(a, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada")  # Cy has just been heard from, so its lease holds and the file is its own
    assert r.returncode == 3 and "occupied: the file demo/store/_impl/__init__.py is held by Cy on card root, last heard from" in r.stdout
    # LEASE-2: an edit in the scratch space, a flash and a try are signs, so a lease is neither silent nor taken after one
    p8(a, "open", "root", "examples/README.md", "--agent", "Cy")
    p8(a, "try", "root", "--agent", "Cy")
    took = subprocess.run([sys.executable, "-c", TAKEN], cwd=a, capture_output=True, text=True, env=dict(ENV, P8_CLOCK=str(tmp_path / "late"))).stdout.splitlines()  # as it stands past the lease
    assert took.pop(0) == "working False"  # LEASE-9: after a sleep past the term Cy holds on, and Ada, the first to ask, takes nothing
    assert took[:3] == ["True", "working False", "working False"]  # only the try is left, then a copy saved a minute before, then only a flash
    assert "took over an expired lease: its lease ran out: Cy was silent on it" in took[3] and took[-1] == "silent True"
    assert "root               open   -" in p8(a, "status", "--cards")  # the card went back to the board
    assert "the file demo/store/_impl/__init__.py to store." in p8(a, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada")  # and carries the file Ada wanted
    quiet_on_another_clone(tmp_path)
    two_clones_one_file(tmp_path)


def quiet_on_another_clone(tmp_path) -> None:
    """LEASE-4, part of the one-holder story: an open asks for a file through the same decision as a claim, so a
    holder quiet past flow.quiet_minutes gives it up to an extend on another clone at once, and a holder still heard
    from keeps it. Where the core came with the tool it also closes the silent card whose work is in (CLI-2) and says
    when a running lease runs out (CLI-3). With LEASE-7, the holder whose card was taken is told so on its next command
    on that card, and to whom."""
    a = designed(os.path.join(str(tmp_path), "two"), "store,orders,api", origin=True)
    p8(a, "set", "flow.quiet_minutes", "1")
    git(a, "commit", "-q", "-am", "a lease of one minute"); git(a, "push", "-q", "--no-verify", "origin", "main")
    p8(a, "init")
    core = subprocess.run([sys.executable, "-c", CORE], cwd=a, capture_output=True, text=True, env=ENV).stdout.strip() == "True"
    clock = os.path.join(str(tmp_path), "two", "clock")  # Ada's work, tool and core alike, stands two and a half minutes ago
    with open(clock, "w") as f:
        f.write("%.3f\n" % (time.time() - 150))
    subprocess.run([sys.executable, "-c", EARLIER], cwd=a, capture_output=True, text=True, env={**ENV, "P8_CLOCK": clock}, check=True)
    git(a, "push", "-q", "--no-verify", "origin", "main")
    p8(a, "claim", "api", "--agent", "Cy"); p8(a, "open", "api", "demo/api/_impl/__init__.py", "--agent", "Cy")  # Cy is heard from now
    b = os.path.join(str(tmp_path), "two", "b")
    git(os.path.dirname(b), "clone", "-q", "origin.git", b)
    p8(b, "claim", "orders", "--agent", "Bram")
    p8(b, "claim", "orders", "--module", "api", "--agent", "Bram", "--why", "orders posts to the api")
    r = run(b, "open", "orders", "demo/api/_impl/__init__.py", "--agent", "Bram")
    assert r.returncode == 3 and "occupied: the file demo/api/_impl/__init__.py is held by Cy on card api, last heard from 0 minutes ago" in r.stdout
    assert "Its lease runs out in 1 minute, at " in r.stdout or not core
    assert "demo/store/" in p8(b, "claim", "orders", "--module", "store", "--agent", "Bram", "--why", "orders reads the store")
    out = p8(b, "open", "orders", "demo/store/_impl/__init__.py", "--agent", "Bram")  # granted at once, asked once
    assert ("closed store for Ada: its work is in" in out if core else "took over an expired lease" in out)
    p8(a, "sync")
    for clone in (a, b):
        assert ("store              done   Ada" if core else "store              open   -") in p8(clone, "status", "--cards", "--all")
    r = run(a, "try", "store", "--agent", "Ada", "--", "true")  # Ada comes back to the card it no longer holds
    assert r.returncode == 3 and "p8: your card store was" in r.stdout and "for Bram: " in r.stdout and "no copy to lose" in r.stdout


def two_clones_one_file(tmp_path) -> None:
    """HOLD-9, part of the one-holder story: of two clones that are granted one file at the same moment, each on its own
    board, one wins at origin: each lease has one file on the board, so the second grant's sync is dropped whole and that
    clone is told who holds the file."""
    race = os.path.join(str(tmp_path), "race")
    a, origin, b = designed(race, "store,orders", origin=True), os.path.join(race, "origin.git"), os.path.join(race, "b")
    p8(a, "claim", "store", "--agent", "Ada")
    git(race, "clone", "-q", origin, b)
    p8(b, "claim", "orders", "--agent", "Bram"); p8(b, "claim", "orders", "--module", "store", "--agent", "Bram", "--why", "the shelf")
    p8(a, "sync")
    offline, shelf = dict(ENV, P8_OFFLINE="1"), "demo/store/_impl/__init__.py"
    for where, card, who in ((a, "store", "Ada"), (b, "orders", "Bram")):  # both are granted the file before either has synced
        r = subprocess.run([sys.executable, P8, "open", card, shelf, "--agent", who], cwd=where, env=offline, capture_output=True, text=True)
        assert r.returncode == 0 and "the file %s to %s" % (shelf, card) in r.stdout, r.stdout + r.stderr
    p8(a, "sync")
    assert "dropped" in p8(b, "sync", ok=False)  # the second grant to reach origin loses whole, its card with it, and the sync fails
    assert "leased by Ada on card store" in p8(b, "who", shelf)
    r = run(b, "open", "orders", "demo/store/_impl/words.py", "--agent", "Bram")  # and Bram goes on with another file
    assert r.returncode == 0, r.stdout + r.stderr
