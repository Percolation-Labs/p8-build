# covers: tool-delivery, tool-claim, tool-check
"""Stories of the transaction: files are edited in a scratch space and arrive in the shared folder whole, by a put or a follow."""
import json, os, shutil, subprocess, sys

from story_kit import ENV, P8, designed, git, p8, run, status

BUILD = '"""%s."""\n\n\ndef build() -> object:\n    """The %s."""\n    return object()\n'


SILENT = ("import sys, time; sys.path.insert(0, %r); then = time.time() - 150; time.time = lambda: then\n"
          "from p8lib.gitio import Args; from p8lib.record import read_card; from p8lib.claim.holding import take; from p8lib.sync import sync\n"
          "sha, c = read_card('store'); c['owner'], c['status'], c['files'] = 'Ada', 'doing', ['demo/store/_impl/words.py']\n"
          "take(Args(card='store', agent='Ada'), c, sha, 'claim', c['surface']); sync()"
          % os.path.dirname(P8))  # Ada claims store with a file open two and a half minutes ago, then says nothing

DATED = ("import sys; sys.path.insert(0, %r); from p8lib.gitio import Args; from p8lib.claim.asking import release\n"
         "release(Args(card='orders', agent='Bob'), [sys.argv[1]], 'opened by an earlier p8')" % os.path.dirname(P8))


def scratch(a: str, card: str, path: str, text: str | None = None) -> str:
    """A file of a card's scratch space, written if text is given."""
    full = os.path.join(a, ".git", "p8", "scratch", card, path)
    if text is not None:
        with open(full, "w") as f:
            f.write(text)
    return full


def passes(a: str, *cmd: str) -> bool:
    return subprocess.run(cmd or (sys.executable, "-B", "-m", "pytest", "-q", "-p", "no:cacheprovider", "tests"), cwd=a, capture_output=True).returncode == 0


def test_files_are_edited_in_scratch_and_put_in_one_step(tmp_path):
    """TXN-1: an agent edits in its card's scratch space, and p8 put brings every finished file into the shared folder in one step.
    With TXN-16, only the one holder of a file puts it: p8 open asks the lease for the file before it copies anything, so a file
    another card has open is refused at open, and a shared file that changed since it was opened stops the put. With LEASE-5, that ask hands over a silent holder's module on another clone.
    A copy opened before leases were per file holds none, so its put asks for it, and is refused when another card has the file.
    With TXN-17, a drop gives a put file back to the trunk's version and keeps the dropper's copy aside.
    With TXN-11, a file a p8 command wrote counts as put, and with TXN-12, a commit prints the p8 open line for the files it closed.
    With TXN-22, a put names each file that was never opened, and with TXN-24, opening it keeps what was written by hand.
    TXN-33: p8 open refuses a path that is no file while words of it are, as several paths given as one word, and opens nothing."""
    a = designed(tmp_path, "store,orders")
    impl, words, theirs = "demo/store/_impl/__init__.py", "demo/store/_impl/words.py", "demo/orders/_impl/__init__.py"
    p8(a, "claim", "store", "--agent", "Ada"); p8(a, "claim", "orders", "--agent", "Bob")
    r = run(a, "open", "store", "%s demo/store/interface.py\n" % impl, "--agent", "Ada")  # TXN-33: two paths in one word are no new file
    assert r.returncode == 1 and "these words of it are: demo/store/interface.py. Give each path as a word of its own." in r.stderr, r.stdout + r.stderr
    assert "new   " in p8(a, "open", "store", impl, words, "--agent", "Ada")
    scratch(a, "store", impl, "from demo.store._impl.words import WORDS\n\ndef build( -> object:\n")  # half an edit
    assert not os.path.exists(os.path.join(a, impl)) and status(a) == ""  # the shared folder holds none of it
    assert not passes(a, sys.executable, os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(__file__))), "tools", "p8.py"),
                      "try", "store", "--agent", "Ada", "--", sys.executable, "-B", "-c", "import demo.store._impl")  # her view does
    scratch(a, "store", impl, "from demo.store._impl.words import WORDS\n\n\ndef build() -> object:\n    return WORDS\n")
    scratch(a, "store", words, 'WORDS: list[str] = ["finished"]\n')
    p8(a, "try", "store", "--agent", "Ada", "--", sys.executable, "-B", "-c", "from demo.store._impl import build; open('said', 'w').write(build()[0])")
    assert open(os.path.join(a, ".git", "p8", "view", "store", "said")).read() == "finished"  # finished in her view, and still not in the shared folder
    p8(a, "open", "orders", theirs, "--agent", "Bob")
    r = run(a, "open", "store", theirs, "--agent", "Ada")  # TXN-16: the open asks the lease, and Bob has that file open and was heard from just now
    assert r.returncode == 3 and "occupied: the file %s is held by Bob on card orders" % theirs in r.stdout and "Its lease runs out in" in r.stdout
    assert not os.path.exists(os.path.join(a, ".git", "p8", "scratch", "store", theirs))  # refused whole: nothing was copied
    assert "put 2 files into the shared folder in one step" in p8(a, "put", "store", "--agent", "Ada")
    assert passes(a) and not [f for f in os.listdir(os.path.join(a, "demo", "store", "_impl")) if ".p8-" in f]
    old = "demo/orders/_impl/old.py"  # Bob's copy as p8 0.0.14 left it: open, and no file lease
    p8(a, "claim", "store", "--module", "orders", "--agent", "Ada", "--why", "the upgrade")
    for wanted in (False, True):
        p8(a, "open", "orders", old, "--agent", "Bob"); scratch(a, "orders", old, "OLD = 1\n")
        subprocess.run([sys.executable, "-c", DATED, old], cwd=a, env=ENV, check=True, capture_output=True)
        assert "nobody has it open" in p8(a, "who", old)
        if wanted:
            p8(a, "open", "store", old, "--agent", "Ada")
        r = run(a, "put", "orders", "--agent", "Bob")
        assert r.returncode == (3 if wanted else 0) and ("held by Ada on card store" if wanted else "the file %s to orders." % old) in r.stdout
        assert os.path.exists(os.path.join(a, old)) != wanted  # a refused put leaves the shared folder as it was
        p8(a, "open", "orders", old, "--agent", "Bob", "--close")
    p8(a, "open", "store", old, "--agent", "Ada", "--close")
    extra = "demo/store/_impl/extra.py"  # TXN-17: a dropped put goes back to the trunk's version, and the copy is kept aside
    p8(a, "open", "store", extra, "--agent", "Ada"); scratch(a, "store", extra, "EXTRA = 1\n"); p8(a, "put", "store", "--agent", "Ada")
    out = p8(a, "open", "store", extra, "--agent", "Ada", "--close")
    assert "the trunk's version is back in the shared folder" in out and not os.path.exists(os.path.join(a, extra))  # the trunk has no such file
    assert open(os.path.join(a, ".git", "p8", "scratch", "store.dropped", extra)).read() == "EXTRA = 1\n" and "nobody has it open" in p8(a, "who", extra)
    by_hand = 'WORDS: list[str] = ["by hand"]\n'  # TXN-22: one new file and one the shared folder has, written with no p8 open
    p8(a, "open", "store", words, "--agent", "Ada", "--close"); scratch(a, "store", extra, "EXTRA = 2\n")
    p8(a, "open", "store", words, "--agent", "Ada"); scratch(a, "store", words, 'WORDS: list[str] = ["finished"]\n'); p8(a, "put", "store", "--agent", "Ada")
    git(a, "add", words); git(a, "commit", "-q", "-m", "words"); p8(a, "open", "store", words, "--agent", "Ada", "--close")
    scratch(a, "store", words, by_hand); scratch(a, "store", "demo/store/_impl/run.pyc", "a run left this, and Git ignores it")
    r = run(a, "put", "store", "--agent", "Ada")
    line = "p8 open store %s %s --agent Ada" % (extra, words)
    assert r.returncode == 1 and "nothing to put" in r.stderr and line in r.stdout and "2 files in your scratch space were never opened" in r.stdout, r.stdout + r.stderr
    assert "yours is kept" in p8(a, "open", "store", words, "--agent", "Ada") and open(scratch(a, "store", words)).read() == by_hand  # TXN-24
    out = p8(a, "put", "store", "--agent", "Ada")
    assert open(os.path.join(a, words)).read() == by_hand and "p8 open store %s --agent Ada" % extra in out  # a put that moves files names what it passed over too
    p8(a, "open", "store", extra, "--agent", "Ada"); p8(a, "open", "store", extra, "--agent", "Ada", "--close")
    kept = [open(os.path.join(a, ".git", "p8", "scratch", d, extra)).read() for d in ("store.dropped", "store.dropped.2")]
    assert kept == ["EXTRA = 1\n", "EXTRA = 2\n"]  # a second drop of a file leaves the first one's copy where it was
    scratch(a, "store", words, 'WORDS: list[str] = ["finished", "again"]\n')
    with open(os.path.join(a, words), "a") as f:
        f.write("# somebody edited the shared file in place\n")
    r = run(a, "put", "store", "--agent", "Ada")
    assert r.returncode == 4 and "changed since you opened it" in r.stdout and "again" not in open(os.path.join(a, words)).read()
    assert "edited in place in the shared folder and never put: " + words in p8(a, "status", "--cards")  # TXN-32 has its own story; the board already says it
    files = [".p8/config.json", ".p8/schematic.json"]  # TXN-11: one written by p8 set alone, one open while p8 cut writes it
    p8(a, "cut", "setup", "--module", "project", "--title", "Set up", "--surface", "project", "--agent", "Cy")
    p8(a, "claim", "setup", "--agent", "Cy")
    p8(a, "set", "flow.card_minutes", "20"); p8(a, "set", "flow.agents", "5")
    p8(a, "open", "setup", files[1], "--agent", "Cy")
    with open(scratch(a, "setup", files[1])) as f:
        mine = f.read().replace("draft, not signed off", "nearly")
    scratch(a, "setup", files[1], mine)
    p8(a, "cut", "later", "--module", "project", "--title", "Later", "--surface", "project", "--agent", "Cy")
    assert "put 1 files" in p8(a, "put", "setup", "--agent", "Cy") and os.path.exists(os.path.join(a, files[0]))  # the put takes away nothing p8 wrote
    out = p8(a, "commit", "setup", "--agent", "Cy", "--no-verify", "-m", "project: set up")
    drawn = subprocess.run(["git", "show", "--name-only", "--format=", "HEAD"], cwd=a, capture_output=True, text=True).stdout.split()
    assert drawn == files and "in place" not in out
    assert "p8 open setup %s --agent Cy" % files[1] in out  # TXN-12
    with open(os.path.join(a, files[1])) as f:
        kept = f.read()
    assert '"nearly"' in kept and '"later"' in kept
    p8(a, "open", "setup", files[0], "--agent", "Cy")
    scratch(a, "setup", files[0], "{")
    assert run(a, "set", "flow.agents", "6").returncode == 1 and open(scratch(a, "setup", files[0])).read() == "{"  # an edit nobody put is never written over
    quiet_on_another_clone(tmp_path)


def quiet_on_another_clone(tmp_path) -> None:
    """LEASE-5, part of the transaction story: p8 open asks for a file through the same decision as a claim, so a
    holder quiet past flow.quiet_minutes on another clone gives it up on that one open.
    With TXN-18: p8 open follows the trunk on origin first wherever it changed a file being opened, so the copy is never a stale base."""
    a = designed(os.path.join(str(tmp_path), "two"), "store,orders", origin=True)
    p8(a, "set", "flow.quiet_minutes", "1")
    git(a, "commit", "-q", "-am", "a lease of one minute"); git(a, "push", "-q", "--no-verify", "origin", "main")
    p8(a, "init")
    subprocess.run([sys.executable, "-c", SILENT], cwd=a, capture_output=True, text=True, env=ENV, check=True)
    b = os.path.join(str(tmp_path), "two", "b")
    git(os.path.dirname(b), "clone", "-q", "origin.git", b)
    p8(b, "claim", "orders", "--agent", "Bob")
    ours, theirs = "demo/orders/_impl/words.py", "demo/store/_impl/words.py"
    os.makedirs(os.path.join(a, os.path.dirname(ours)), exist_ok=True)
    with open(os.path.join(a, ours), "w") as f:
        f.write("WORDS = 0\n")
    git(a, "add", ours); git(a, "commit", "-q", "-m", "landed after b cloned"); git(a, "push", "-q", "--no-verify", "origin", "main")
    opened = p8(b, "open", "orders", ours, theirs, "--agent", "Bob")  # one ask, granted at once: Ada's lease on the file ran out
    assert "took over an expired lease" in opened and "the file %s to orders." % theirs in opened
    assert open(scratch(b, "orders", ours)).read() == "WORDS = 0\n"  # TXN-18: copied from what a landed, not from b's stale clone
    scratch(b, "orders", ours, "WORDS = 1\n")
    assert "put 1 files" in p8(b, "put", "orders", "--agent", "Bob")  # the card holds a file it put under the neighbour
    scratch(b, "orders", theirs, "WORDS = 2\n")
    out = p8(b, "put", "orders", "--agent", "Bob")
    assert "put 1 files" in out and open(os.path.join(b, theirs)).read() == "WORDS = 2\n"
    p8(a, "sync")
    for clone in (a, b):
        assert "store              open   -" in p8(clone, "status", "--cards", "--all")


def test_a_commit_takes_what_was_put_and_a_follow_lands_the_trunk(tmp_path):
    """TXN-3: a commit takes the files its card put, and a take-back leaves nothing staged. With TXN-32, a file edited in place is a fault line on the board that no commit takes.
    With TXN-5, p8 follow puts the trunk's files into the shared folder of any machine in one step and replays what was not delivered.
    With TXN-14, p8 put refuses a file over the caps.
    With TXN-13, it waits for a commit that is being verified, and with TXN-35 for one held with the kind of lock p8b takes.
    With LEASE-1, it first gives up the view checkout and the scratch space of every card that has ended, and touches nothing of a card in hand.
    With TXN-23, what the trunk does not hold is moved aside and named when a scratch space is cleared. With DONE-4, a done card opens no file."""
    a, two = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "two")
    impl, config = "demo/store/_impl/__init__.py", os.path.join(a, ".p8", "config.json")
    with open(config) as f:
        settings = json.load(f)
    with open(config, "w") as f:
        json.dump({**settings, "delivery": {"pull_requests": False}}, f)
    git(a, "commit", "-q", "-am", "settings"); git(a, "push", "-q", "origin", "main")
    git(str(tmp_path), "clone", "-q", str(tmp_path / "origin.git"), two)
    p8(a, "claim", "store", "--agent", "Ada"); p8(a, "claim", "orders", "--agent", "Bob")
    p8(a, "open", "store", impl, "--agent", "Ada")
    scratch(a, "store", impl, "import demo.nothing\n" + BUILD % ("Store", "store"))
    p8(a, "put", "store", "--agent", "Ada")
    r = run(a, "commit", "store", "--agent", "Ada", "-m", "store: build")
    assert r.returncode == 5 and "nothing is left staged" in r.stdout and status(a) == "?? demo/store/_impl/\n" and os.path.exists(scratch(a, "store", impl))
    os.makedirs(os.path.join(a, "demo", "orders", "_impl"))
    with open(os.path.join(a, "demo", "orders", "_impl", "__init__.py"), "w") as f:
        f.write(BUILD % ("Orders", "orders"))  # Bob edits in place
    assert "1 files of the module orders were edited in place" in p8(a, "status", "--cards")
    r = run(a, "commit", "orders", "--agent", "Bob", "-m", "orders: build")
    assert r.returncode == 4 and "never put, not committed" in r.stdout
    shared = open(os.path.join(a, impl)).read()  # TXN-14: what is over a cap is named before anyone else sees it
    scratch(a, "store", impl, BUILD % ("Store", "store") + "\n\ndef long(n: int) -> int:\n" + "    n += 1\n" * 45 + "    return n\n" + "# a line\n" * 300)
    r = run(a, "put", "store", "--agent", "Ada")
    assert r.returncode == 4 and "long: 47 lines, the limit is 40" in r.stdout and "lines, the cap is 300" in r.stdout and "nothing was put" in r.stdout
    assert open(os.path.join(a, impl)).read() == shared
    assert "not read: 1 files the card store has open" in run(a, "check").stderr  # CHK-25
    scratch(a, "store", impl, "from demo.orders.interface import Orders\n" + BUILD % ("Store", "store"))  # PHIL-22: an arrow that is not drawn is answered without a clean copy
    p8(a, "put", "store", "--agent", "Ada")
    r = run(a, "commit", "store", "--agent", "Ada", "-m", "store: build")
    said = r.stdout + r.stderr
    assert r.returncode == 5 and "no arrow store -> orders" in said and "no test was run" in said, said
    scratch(a, "store", impl, BUILD % ("Store", "store"))
    p8(a, "put", "store", "--agent", "Ada")
    again, never = BUILD % ("Store", "store") + "# edited again after its put\n", "demo/store/_impl/never.py"
    scratch(a, "store", impl, again); scratch(a, "store", never, "NEVER = 'opened'\n")  # TXN-23: neither is in the commit
    with open(os.path.join(a, ".git", "index.lock"), "w"):  # TXN-9: another agent's Git command holds the index for a moment
        subprocess.Popen(["sh", "-c", "sleep 1; rm -f .git/index.lock"], cwd=a)
    assert "committed" in p8(a, "commit", "store", "--agent", "Ada", "-m", "store: build") and open(scratch(a, "store", impl)).read() == again
    assert subprocess.run(["git", "show", "--name-only", "--format=", "HEAD"], cwd=a, capture_output=True, text=True).stdout.split() == [impl]
    git(a, "push", "-q", "origin", "main")
    # LEASE-1: a long-lived workspace keeps no checkout and no scratch space for a card that has ended
    p8(a, "try", "store", "--agent", "Ada"); p8(a, "try", "orders", "--agent", "Bob")  # a view checkout each
    out, aside = p8(a, "done", "store", "--agent", "Ada"), os.path.join(a, ".git", "p8", "scratch", "store.dropped")
    assert all("%s, now at %s" % (p, os.path.join(aside, p)) in out for p in (impl, never)) and not os.path.exists(scratch(a, "store", impl)), out
    assert open(os.path.join(aside, impl)).read() == again and open(os.path.join(aside, never)).read() == "NEVER = 'opened'\n"
    r = run(a, "open", "store", impl, "--agent", "Ada")  # DONE-4: refused before an agent edits for nothing
    assert r.returncode == 1 and "store is done, closed by Ada" in r.stderr and "p8 cut <new-card>" in r.stderr and not os.path.exists(scratch(a, "store", impl))
    view, stale = os.path.join(a, ".git", "p8", "view"), os.path.join(a, ".git", "p8", "scratch", "store")
    os.makedirs(os.path.join(stale, os.path.dirname(impl)))  # the space an older p8 left behind when the card closed
    shutil.copy2(os.path.join(a, impl), os.path.join(stale, impl))  # the trunk holds this one, so it goes
    with open(os.path.join(stale, "snapshot.py"), "w") as f:
        f.write("# a file no commit holds\n")
    out = p8(a, "follow")
    assert "1 view checkout(s) and 1 scratch space(s)" in out and "snapshot.py, now at %s" % os.path.join(aside, "snapshot.py") in out
    assert os.path.exists(os.path.join(aside, "snapshot.py")) and impl not in out and not os.path.exists(aside + ".2")
    assert not os.path.exists(stale) and not os.path.exists(os.path.join(view, "store"))
    assert os.path.isdir(os.path.join(view, "orders"))  # Bob holds orders, so nothing of his is touched whatever its age
    worktrees = subprocess.run(["git", "worktree", "list"], cwd=a, capture_output=True, text=True).stdout
    assert "view/orders" in worktrees and "view/store" not in worktrees  # Git gave the checkout up, so no administrative file is stale
    readme = os.path.join(two, "README.md")  # TXN-5: the second machine has a commit of its own and the trunk has moved
    with open(readme, "a") as f:
        f.write("a line from the second machine\n")
    git(two, "commit", "-q", "-am", "readme: a line")
    with open(readme, "a") as f:
        f.write("not committed\n")
    held = ("import fcntl, os, time; os.makedirs('.git/p8', exist_ok=True); f = open('.git/p8/commit.lock', 'w'); fcntl.lockf(f, fcntl.LOCK_EX); f.write('the commit of Ada'); f.flush(); "
            "print('held', flush=True); time.sleep(1.5); open('verified', 'w').close()")
    holder = subprocess.Popen([sys.executable, "-c", held], cwd=two, stdout=subprocess.PIPE, text=True)
    assert holder.stdout and holder.stdout.readline() == "held\n"  # TXN-13: a commit is being verified, and may yet be taken back
    out = p8(two, "follow")
    assert "waiting for the commit of Ada" in out and os.path.exists(os.path.join(two, "verified")) and holder.wait() == 0
    os.remove(os.path.join(two, "verified"))
    assert "1 local commits replayed on top. 1 files arrived" in out and passes(two)
    assert status(two) == " M README.md\n" and os.path.exists(os.path.join(two, impl))  # uncommitted work the trunk does not touch stays
    os.remove(os.path.join(a, "README.md"))
    git(a, "commit", "-q", "-am", "readme leaves"); git(a, "push", "-q", "origin", "main")
    r = run(two, "follow")
    assert r.returncode != 0 and "both changed README.md. Two finished files disagree" in r.stderr and os.path.exists(readme)  # never a merge by hand
