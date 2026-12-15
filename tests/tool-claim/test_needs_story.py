# covers: tool-claim, tool-record
"""Stories of needs: read by file, taken by one taker, one at a time or all at once, and closed by the line that answers them.
And the other answer to a refusal, a wait (ADR M9): woken on the release, in the order refused."""
import json, os, subprocess, sys, time

from story_kit import ENV, P8, clock, designed, git, more, p8, put, run

FILE = "demo/orders/interface.py"
HELD = "demo/store/_impl/__init__.py"


def words_only(a: str, text: str) -> None:
    """A need with words and no file, as the record holds it from before a need named a file. The tool no longer writes
    one (an event is a case of the type Event), so the story writes that commit itself, as the tool wrote it then."""
    def out(*args: str) -> str:
        return subprocess.run(["git", "-c", "user.name=Eve", "-c", "user.email=Eve@p8.local", *args], cwd=a, check=True,
                              capture_output=True, text=True).stdout.strip()
    old = {"agent": "Eve", "kind": "need", "project": os.path.basename(a), "t": round(time.time(), 3), "text": text}
    tip = out("rev-parse", "p8-board")
    made = out("commit-tree", tip + "^{tree}", "-p", tip, "-m", "%s: Eve: %s\n\n%s" % (old["project"], text, json.dumps(old, sort_keys=True)))
    out("update-ref", "refs/heads/p8-board", made, tip)
    p8(a, "sync")


def asked(tmp_path) -> tuple[str, str]:
    """Two machines that have both read the same two needs on one file, and a need with words and no file."""
    a = designed(tmp_path, "store,orders", origin=True)
    b = os.path.join(str(tmp_path), "b")
    subprocess.run(["git", "clone", "-q", os.path.join(str(tmp_path), "origin.git"), b], check=True, capture_output=True)
    p8(a, "need", FILE, "--agent", "Ada", "--why", "a total on an order")
    words_only(a, "a need with words only")  # any record reads, whatever fields it has
    p8(b, "need", FILE, "--agent", "Bram", "--why", "the total as text")
    return a, b


def race(a: str, b: str, *selection: str) -> tuple[str, str, str]:
    """Both machines go for the needs on the file at once: what the taker was told, what the other was told, and who took them."""
    racers = [subprocess.Popen([sys.executable, P8, "needs", "--take", *(selection or (FILE,)), "--agent", who], cwd=cwd, stdout=subprocess.PIPE, text=True, env=ENV)
              for cwd, who in ((a, "Cora"), (b, "Dov"))]
    said = [r.communicate()[0] for r in racers]
    assert sorted(r.returncode for r in racers) == [0, 3], said
    won, lost = (said[0], said[1]) if racers[0].returncode == 0 else (said[1], said[0])
    return won, lost, "Cora" if racers[0].returncode == 0 else "Dov"


def named(a: str) -> dict[str, str]:
    """The name an Answers line gives each unclaimed need, by what the need asked for."""
    return {n["why"]: n["id"] for g in json.loads(p8(a, "needs", "--json")) for n in g["needs"]}


def said(everything: str, why: str) -> str:
    """Where the record says one need stands, as p8 needs --all prints it in brackets after what the need asked for."""
    return next(l.split(why, 1)[1].strip() for l in everything.splitlines() if why in l)


def answer(a: str, agent: str, message: str) -> None:
    """A commit on the card that changes the file the needs are about and carries the lines that answer them."""
    put(a, "needs-contracts", agent, more(a, FILE, "# changed\n"))
    p8(a, "commit", "needs-contracts", "--agent", agent, "--no-verify", "-m", message)


def apart(a: str) -> None:
    """NEED-3: one need of a file is taken on its own, one Answers line closes one need, and a line that names a need
    closes the need it names, so two needs from one agent on one card are answered apart, each with its own verdict."""
    p8(a, "need", FILE, "--agent", "Eve", "--why", "the total rounded")
    p8(a, "need", FILE, "--agent", "Eve", "--why", "the total in words")
    ids = named(a)
    took = p8(a, "needs", "--take", FILE, "--agent", "Ada", "--need", ids["the total rounded"])
    assert "took 1 needs on %s for Ada: %s" % (FILE, ids["the total rounded"]) in took  # one need, not every need on the file
    left = p8(a, "needs")
    assert ids["the total in words"] in left and ids["the total rounded"] not in left
    assert run(a, "needs", "--take", FILE, "--agent", "Ada", "--need", "n-000000").returncode != 0
    p8(a, "needs", "--take", FILE, "--agent", "Ada")  # the rest of them, so both of Eve's needs are taken on the one card
    answer(a, "Ada", "orders: the total is money\n\nAnswers: Eve (%s): the total in words: refused, words belong to the client"
           % ids["the total in words"])
    everything = p8(a, "needs", "--all")
    assert said(everything, "the total in words").endswith(": refused]")  # the line named the newer need, and refused that one
    assert said(everything, "the total rounded") == "[taken by Ada on card needs-contracts]"  # one line closed one need
    answer(a, "Ada", "orders: the total is rounded to the penny\n\nAnswers: Eve: the total rounded: taken in")
    assert said(p8(a, "needs", "--all"), "the total rounded").endswith(": taken in]")


def unfiled(a: str, b: str) -> None:
    """NEED-5: a bus-only need is taken by id once and answered without assigning a fictitious file.
    NEED-7: with no --card, as the help and the refusal at the cap say it, a need that names no file or whose file is in no module is
    taken all the same. The record says it with a note, since every p8 up to 0.0.19 refuses a take that names no card."""
    words_only(a, "a second need with words only")
    ids = named(a)
    first, second = ids["a need with words only"], ids["a second need with words only"]
    assert run(a, "needs", "--take", "--agent", "Ada").returncode != 0
    assert run(a, "needs", "--take", "--agent", "Ada", "--need", "n-000000").returncode != 0
    assert run(a, "needs", "--take", FILE, "--agent", "Ada", "--need", first).returncode != 0
    p8(b, "sync")
    won, lost, taker = race(a, b, "--need", first, "--card", "needs-contracts")
    assert first in won and "(no file named)" in won and "taken by %s" % taker in lost
    answer(a, "Ada", "orders: a question can be answered without a file\n\nAnswers: Eve (%s): the word-only need: taken in" % first)
    everything = p8(a, "needs", "--all")
    assert said(everything, "a need with words only").endswith(": taken in]")
    assert said(everything, "a second need with words only") == "[unclaimed]"
    p8(a, "need", "in-no-module.txt", "--agent", "Eve", "--why", "a file nobody owns")
    assert "No card attached." in p8(a, "needs", "--take", "--need", second, "--agent", "Ada")
    assert "in no module, so no card was opened" in p8(a, "needs", "--take", "in-no-module.txt", "--agent", "Ada")
    everything = p8(a, "needs", "--all")
    assert said(everything, "a second need with words only") == said(everything, "a file nobody owns") == "[taken by Ada]"
    heard = p8(b, "sync") + p8(b, "hear", "--kind", "note", "--to", "Eve")
    assert "took %s (a second need with words only) on (no file named), asked by Eve, with no card" % second in heard
    assert run(b, "needs", "--take", "--need", second, "--agent", "Bram").returncode == 3  # taken once, whoever asks next
    answer(a, "Ada", "orders: both without a card\n\nAnswers: Eve (%s): the word-only need: taken in" % second)
    assert said(p8(a, "needs", "--all"), "a second need with words only").endswith(": taken in]")
    p8(a, "need", "@unfiled", "--agent", "Eve", "--why", "a real path keeps its own claims")
    p8(a, "needs", "--take", "@unfiled", "--agent", "Ada", "--card", "needs-contracts")
    left = p8(a, "needs")
    assert second not in left and first not in left and "a real path" not in left
    assert said(p8(a, "needs", "--all"), "a need with words only").endswith(": taken in]")


def at(a: str, name: str) -> str:
    """The full hash a name stands for in a clone."""
    return subprocess.run(["git", "rev-parse", name], cwd=a, check=True, capture_output=True, text=True).stdout.strip()


def closed_without_a_commit(a: str, b: str) -> None:
    """NEED-6: a need an earlier commit answered is closed by naming that commit, and a stale one by the reason, with no
    commit of files. The commit must be on origin's trunk, all the needs named are judged before one is closed, a need
    in another agent's hands is refused, and the agent that asked is told."""
    for why in ("an old wish", "a stale wish", "a wish of its time", "a wish in hand"):
        p8(a, "need", FILE, "--agent", "Eve", "--why", why)
    ids = named(a)
    p8(a, "needs", "--take", FILE, "--agent", "Ada", "--need", ids["a wish in hand"], "--card", "needs-contracts")
    origin, local = os.path.join(os.path.dirname(a), "origin.git"), at(a, "HEAD")
    landed = subprocess.run(["git", "commit-tree", "main^{tree}", "-p", "main", "-m", "landed since"], cwd=origin, check=True, capture_output=True, text=True).stdout.strip()
    git(origin, "update-ref", "refs/heads/main", landed)  # it landed on origin, and neither clone has fetched it
    old, stale, late, hand = (ids[w] for w in ("an old wish", "a stale wish", "a wish of its time", "a wish in hand"))
    for wrong, said_why in (((old,), "say what closes the need"), ((old, "--commit", landed, "--why", "both"), "and not both"),
                            ((old, "--commit", "0123abc"), "no commit 0123abc"), ((old, "--commit", local), "not on origin's trunk yet"),
                            ((old, "n-000000", "--why", "w"), "no need n-000000"), ((old, hand, "--why", "w"), "in the hands of Ada")):
        refused = run(a, "needs", "--close", *wrong, "--agent", "Bram")
        assert refused.returncode == 1 and said_why in refused.stderr, refused
    assert said(p8(a, "needs", "--all"), "an old wish") == "[unclaimed]"  # a refusal closed nothing, not even the good one it named
    trunk = at(a, "HEAD")
    racers = [subprocess.Popen([sys.executable, P8, "needs", "--close", *what, "--agent", "Bram"], cwd=cwd, env=ENV, stderr=subprocess.PIPE, text=True)
              for cwd, what in ((a, (old, "--commit", landed[:10])), (b, (stale, late, "--why", "the client went another way")))]
    assert [(r.communicate()[1], r.returncode) for r in racers] == [("", 0)] * 2  # two machines on one file: neither closing is lost
    p8(a, "sync")
    everything = p8(a, "needs", "--all")
    assert said(everything, "an old wish") == "[answered in %s, closed by Bram]" % landed[:8]
    assert said(everything, "a stale wish") == said(everything, "a wish of its time") == "[closed by Bram: the client went another way]"
    assert not {old, stale, late} & set(named(a).values()) and at(a, "HEAD") == trunk
    told = p8(a, "hear", "--kind", "note", "--to", "Eve")
    assert "your need %s on %s (an old wish) is answered by the commit %s" % (old, FILE, landed[:8]) in told and "closed: the client went another way" in told
    assert "closed already" in run(a, "needs", "--close", old, "--agent", "Bram", "--why", "again").stderr
    p8(a, "needs", "--close", hand, "--agent", "Ada", "--why", "no longer asked")  # its own holder closes it, and the card counts it
    assert said(p8(a, "needs", "--all"), "a wish in hand") == "[closed by Ada: no longer asked]"


def test_needs_on_a_file_are_taken_once_and_closed_by_an_answer(tmp_path):
    """NEED-1: every need on a file is taken in one step by exactly one taker, and a card is opened for the owning module nobody holds.
    Merged with NEED-2 through NEED-8: each follows a need from asked to answered, including one with no file, and
    with WAIT-2 and WAIT-3, the other answer to a refusal. P8-29: p8 needs --take and --close take and close needs, and need --agent;
    the old p8 take and p8 close-need answer with what to use. P8-33: p8 open --wait, and --look to look once, waits for
    what was refused as p8 wait did, and p8 open --close closes open files as p8 drop did; both old names answer with what to use.
    P8-34: p8 park <card> --open hands a card back to the board as p8 hand-back did: its holder at any time, anyone once the
    holder is silent; it says who hands it back with --agent."""
    a, b = asked(tmp_path)
    listed = p8(b, "needs")
    assert "%s: module contracts, nobody holds it" % FILE in listed and "(no file named): in no module" in listed
    assert listed.index("Ada at") < listed.index("Bram at") and "3 needs on 2 files" in listed
    p8(a, "sync")  # both devices now read the same two needs, and both go for them
    won, lost, taker = race(a, b)
    assert "took 2 needs on %s for %s" % (FILE, taker) in won and "opened card needs-contracts" in won
    assert "taken by %s on card needs-contracts" % taker in lost
    assert FILE not in p8(a, "needs") and "[taken by %s on card needs-contracts]" % taker in p8(a, "needs", "--all")
    assert "[needs 2, answered 0]" in p8(a, "status", "--cards")
    # NEED-2: a taken need is closed by a commit on its card that carries an Answers line naming the agent who asked
    p8(a, "claim", "needs-contracts", "--agent", "Ada")
    assert run(a, "needs", "--take", FILE, "--agent", "Eve").returncode == 3
    assert run(a, "needs", "--take", FILE).stderr == "p8: say who you are: --agent <you>\n"
    assert run(a, "take", FILE, "--agent", "Eve").stderr.startswith("p8: there is no command take any more. Use: p8 needs --take <path> --agent <you>")
    assert "Use: p8 needs --close <need>..." in run(a, "close-need", "n-0", "--agent", "Eve").stderr
    answer(a, "Ada", "orders: an order has a total\n\nAnswers: Ada: a total on an order: taken in")
    everything = p8(a, "needs", "--all")
    assert "a total on an order [answered by %s in" % taker in everything and "the total as text [taken by %s on card needs-contracts]" % taker in everything
    assert "[needs 2, answered 1]" in p8(a, "status", "--cards")
    apart(a)
    assert "[needs 4, answered 3]" in p8(a, "status", "--cards")
    unfiled(a, b)
    closed_without_a_commit(a, b)
    assert "[needs 7, answered 5]" in p8(a, "status", "--cards")
    over(a, b)
    a_waiter_wakes_on_the_release(tmp_path)
    a_wait_sees_what_an_open_sees(tmp_path)
    two_that_wait_on_each_other(tmp_path)


def over(a: str, b: str) -> None:
    """NEED-8: a need whose asker opened the file since, or whose asker finished every card it had when it asked, waits for
    nobody: p8 needs, p8 status and a take of the file pass over it, p8 needs --all gives the reason, and it can be taken by its id."""
    p8(a, "sync")
    others = lambda: int(p8(a, "status").split(" unclaimed needs")[0].rsplit("\n", 1)[1])
    had = others()
    p8(a, "claim", "store", "--agent", "Cy")
    p8(a, "need", HELD, "--agent", "Cy", "--why", "a shelf of its own")
    p8(a, "need", "demo/store/interface.py", "--agent", "Cy", "--why", "a shelf said aloud")
    assert others() == had + 2
    p8(a, "open", "store", HELD, "--agent", "Cy")
    assert others() == had + 1 and "a shelf of its own" not in p8(a, "needs")
    assert said(p8(a, "needs", "--all"), "a shelf of its own") == "[waits for nobody: Cy opened the file since]"
    refused = run(a, "needs", "--take", HELD, "--agent", "Bram")
    assert refused.returncode == 1 and "nobody waits for the needs on %s any more" % HELD in refused.stderr, refused
    p8(a, "open", "store", HELD, "--agent", "Cy", "--close")
    assert run(a, "hand-back", "store", "--agent", "Cy", "--why", "w").stderr.startswith("p8: there is no command hand-back any more. Use: p8 park <card> --open")
    assert run(a, "park", "store", "--open", "--why", "not now").stderr == "p8: say who hands the card back: --agent <you>\n"
    assert "store is back on the board: open, with no holder" in p8(a, "park", "store", "--open", "--agent", "Cy", "--why", "not now")  # P8-34
    p8(a, "park", "store", "--agent", "Cy", "--why", "not now")
    assert others() == had and said(p8(a, "needs", "--all"), "a shelf said aloud") == "[waits for nobody: its card store is parked]"
    late = next(n["id"] for g in json.loads(p8(a, "needs", "--all", "--json")) for n in g["needs"] if n["why"] == "a shelf said aloud")
    assert "took 1 needs on demo/store/interface.py for Bram: %s" % late in p8(a, "needs", "--take", "--need", late, "--agent", "Bram")


def a_waiter_wakes_on_the_release(tmp_path) -> None:
    """WAIT-2, part of the first needs story, since a wait is the other answer to a refusal: a refused open offers p8 open --wait, which wakes within seconds of the holder's release on another clone,
    watching origin's board ref, while a later waiter is told who was refused first."""
    a = designed(os.path.join(str(tmp_path), "w"), "store,orders,api", origin=True)
    p8(a, "init")
    p8(a, "claim", "store", "--agent", "Ada"); p8(a, "open", "store", HELD, "--agent", "Ada")
    b, c = (os.path.join(str(tmp_path), "w", n) for n in ("b", "c"))
    for clone in (b, c):
        git(os.path.dirname(clone), "clone", "-q", "origin.git", clone)
    p8(b, "claim", "orders", "--agent", "Bram"); p8(c, "claim", "api", "--agent", "Cy")
    refused = run(b, "open", "orders", HELD, "--agent", "Bram")
    assert refused.returncode == 3 and "Or wait, woken as soon as it frees, in the order asked: p8 open orders %s --agent Bram --wait" % HELD in refused.stdout
    assert run(c, "open", "api", HELD, "--agent", "Cy").returncode == 3  # Cy is refused after Bram
    looked = run(b, "open", "orders", HELD, "--agent", "Bram", "--look")  # P8-33
    assert run(b, "wait", "orders", HELD, "--agent", "Bram").stderr.startswith("p8: there is no command wait any more. Use: p8 open <card> <path>... --agent <you> --wait")
    assert run(b, "drop", "orders", HELD, "--agent", "Bram").stderr.startswith("p8: there is no command drop any more. Use: p8 open <card> <path>... --agent <you> --close")
    assert looked.returncode == 3 and "%s is held by Ada on card store" % HELD in looked.stdout
    waiting = subprocess.Popen([sys.executable, P8, "open", "orders", HELD, "--agent", "Bram", "--wait", "--every", "0.5"],
                               cwd=b, env=ENV, stdout=subprocess.PIPE, text=True)
    time.sleep(1)
    p8(a, "open", "store", HELD, "--agent", "Ada", "--close")  # the release, on another clone
    released = time.time()
    out, _ = waiting.communicate(timeout=60)
    assert waiting.returncode == 0 and out.startswith("free: %s" % HELD)
    assert time.time() - released < 15  # woken by the board moving, not by the end of Ada's lease
    cy = run(c, "open", "api", HELD, "--agent", "Cy", "--look")  # free now, but Bram was refused it first
    assert cy.returncode == 3 and "%s is free, and Bram was refused it first" % HELD in cy.stdout
    p8(b, "open", "orders", HELD, "--agent", "Bram")
    assert "held by Bram on card orders" in run(c, "open", "api", HELD, "--agent", "Cy", "--look").stdout


def two_that_wait_on_each_other(tmp_path) -> None:
    """WAIT-4, part of the first needs story: a wait looks again whenever this clone's board moves, so a close made on this
    clone, with no origin, wakes it. WAIT-5: a wait says what it waits for, another card's open copy or a card in hand, and
    names two cards that wait on each other, with the one that gives way."""
    a, mine = designed(os.path.join(str(tmp_path), "here"), "store,orders"), "demo/orders/_impl/more.py"
    p8(a, "claim", "store", "--agent", "Ada"); p8(a, "claim", "orders", "--agent", "Bram")
    p8(a, "open", "orders", mine, "--agent", "Bram"); p8(a, "open", "store", HELD, "--agent", "Ada")
    assert run(a, "open", "orders", HELD, "--agent", "Bram").returncode == 3 and run(a, "open", "store", mine, "--agent", "Ada").returncode == 3
    looked = run(a, "open", "orders", HELD, "--agent", "Bram", "--look").stdout
    assert "%s is held by Ada on card store" % HELD in looked and "an open copy, so this waits for it to be closed" in looked, looked
    assert "card orders and card store wait on each other" in looked and "store gives way: its holder closes %s" % HELD in looked, looked
    waiting = subprocess.Popen([sys.executable, P8, "open", "orders", HELD, "--agent", "Bram", "--wait", "--every", "0.3"], cwd=a, env=ENV, stdout=subprocess.PIPE, text=True)
    time.sleep(1.5)
    p8(a, "open", "store", HELD, "--agent", "Ada", "--close")
    out, _ = waiting.communicate(timeout=30)
    assert waiting.returncode == 0 and "free: %s" % HELD in out and "wait on each other" in out, out
    held = run(a, "open", "orders", "store", "--agent", "Bram", "--look")
    assert held.returncode == 3 and "card store is in the hands of Ada" in held.stdout, held.stdout


# p8 open --look with no p8b beside the tool, and no release installed to hand the command to
NO_CORE = """
import sys
sys.path.insert(0, sys.argv[1])
sys.argv = ["p8"] + sys.argv[2:]
from p8lib import check
check.builds = lambda _: []
from p8lib.cli import main
main()
"""


def a_wait_sees_what_an_open_sees(tmp_path) -> None:
    """WAIT-3, part of the first needs story: p8 open --wait reads who holds a file by the one rule p8 open is decided by, so a
    holder that put the file and still works on it in its scratch space holds it for both; and with no p8b to read
    the leases a wait says so, and never that a file is free."""
    a = designed(os.path.join(str(tmp_path), "seen"), "store,orders")
    with clock(-30):  # Ada's last event is past her term, and her copy in the scratch space changes now
        p8(a, "claim", "store", "--agent", "Ada"); p8(a, "claim", "orders", "--agent", "Bram")
        put(a, "store", "Ada", {HELD: "SHELF = 1\n"})
    with open(os.path.join(a, ".git", "p8", "scratch", "store", HELD), "w") as f:
        f.write("SHELF = 2\n")
    assert run(a, "open", "orders", HELD, "--agent", "Bram").returncode == 3
    looked = run(a, "open", "orders", HELD, "--agent", "Bram", "--look")
    assert looked.returncode == 3 and "%s is held by Ada on card store" % HELD in looked.stdout, looked.stdout + looked.stderr
    blind = subprocess.run([sys.executable, "-c", NO_CORE, os.path.dirname(P8), "open", "orders", HELD, "--agent", "Bram", "--look"],
                           cwd=a, env=dict(ENV, P8_HANDED_ON="1"), capture_output=True, text=True)
    assert blind.returncode == 1 and "free" not in blind.stdout and "no release of p8 is installed to ask instead" in blind.stderr, blind.stdout + blind.stderr
