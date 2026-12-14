# covers: tool-claim, tool-export
"""The story of finished work that never arrived: a card reads as done, and the board says that its commit was not delivered."""
import json, os, subprocess, sys

from story_kit import ENV, P8, clock, designed, git, p8, put

LATER = """
import runpy, sys, time
later = time.time() + 60 * float(sys.argv.pop(1))
time.time = lambda: later
sys.argv[0] = %r
runpy.run_path(sys.argv[0], run_name="__main__")
""" % P8  # the tool as it answers that many minutes from now

CLOSED = """
import sys; sys.path.insert(0, %r)
import p8lib.export.state
from p8lib.record import event, read_card, write_card
card, agent, commit, mark = sys.argv[1:]
if mark != "recorded":
    event("commit", agent=agent, card=card, commit=commit, files=1, waited=0.0)
if mark == "taken_back":
    event("taken_back", agent=agent, card=card, commit=commit, why="its tests failed")
sha, c = read_card(card)
write_card(card, {**c, "status": "done", "owner": agent, **({"no_commit": "a visit"} if mark == "no_commit" else {})}, sha, "done", agent=agent)
""" % os.path.dirname(P8)  # a card closed in another clone, as its record reaches this one


def said(cwd: str, *args: str) -> str:
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, check=True, env=ENV).stdout


def test_a_done_card_names_the_commit_nobody_delivered(tmp_path, monkeypatch):
    """FLAG-6: p8 status and p8 board print a fault line for each card done longer ago than six times flow.card_minutes that has a commit on the
    record and whose Card line no commit on origin's trunk carries, with the agents, the commits, the minutes and what delivers it from where it is.
    FLAG-7: a card marked no_commit, one whose commit was taken back, one that landed under another hash, and a project with no
    origin or with a part of its history are not named; it costs one start of Git, two when a card is named, and the state file on the board never holds it."""
    a, host = designed(tmp_path, "store,orders,bills,till,shelf", origin=True), str(tmp_path / "host")

    def named(minutes: int, command: str = "status") -> dict[str, str]:
        out = said(a, sys.executable, "-c", LATER, str(minutes), command)
        return {l.split()[4]: l for l in out.splitlines() if l.startswith("fault line") and "is done, and no commit on origin's trunk" in l}

    p8(a, "claim", "store", "--agent", "Ada")
    put(a, "store", "Ada", {"demo/store/_impl/words.py": '"""Words."""\n'})
    p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "store: words")
    mine = said(a, "git", "rev-parse", "--short", "HEAD").strip()
    git(a, "branch", "waits"); git(a, "commit", "-q", "--allow-empty", "-m", "nothing of a card")
    beside = said(a, "git", "commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "shelf: a shelf\n\nCard: shelf").strip()
    for card, agent, commit, mark in (("store", "Ada", mine, "recorded"), ("orders", "Bram", "deadbee1", ""), ("bills", "Cal", "deadbee2", "no_commit"),
                                      ("till", "Dee", "deadbee3", "taken_back"), ("shelf", "Eve", beside[:8], "")):
        said(a, sys.executable, "-c", CLOSED, card, agent, commit, mark)
    assert named(58) == {}  # a short wait is how delivery goes
    late = named(61)
    assert sorted(late) == ["orders", "shelf", "store"] and late == named(61, "board")
    trunk = said(a, "git", "rev-parse", "--short=8", "origin/main").strip()
    assert late["store"].endswith("last seen here at %s, carries it: %s by Ada. It has waited 61 minutes for delivery, past the 60 that are "
                                  "6 times flow.card_minutes. This clone's trunk holds it: deliver it with p8 pr." % (trunk, mine))
    assert "This clone does not hold deadbee1, so it is only in the clone of Bram, which must not be reset" in late["orders"]
    assert "not on its trunk, so a branch may be waiting to land: git branch -a --contains %s." % beside[:8] in late["shelf"]
    p8(a, "say", "note", "--agent", "Ada", "--text", "an event writes the state file")
    path = next(p for p in said(a, "git", "ls-tree", "-r", "--name-only", "p8-board").split() if p.endswith("/state.json"))
    assert "is done, and no commit" not in said(a, "git", "show", "p8-board:" + path)  # what one clone holds is no news for another
    (tmp_path / "a" / ".git" / "shallow").write_text("")
    assert named(61) == {}  # the older history is not here, so nothing can be said of it
    (tmp_path / "a" / ".git" / "shallow").unlink()

    # the host lands the store by rebase, under another hash, and the others squashed into one commit with their Card lines in the middle
    git(str(tmp_path), "clone", "-q", os.path.join(str(tmp_path), "origin.git"), host)
    git(host, "commit", "-q", "--allow-empty", "-m", "meanwhile"); git(host, "fetch", "-q", a, "waits"); git(host, "cherry-pick", "FETCH_HEAD")
    with open(os.path.join(host, "README.md"), "a") as f:
        f.write("a shelf\n")
    git(host, "commit", "-q", "-am", "two at once\n\n* orders: built\n\nCard: orders\nAgent: Bram\n\n* a shelf\n\nCard: shelf\n\nand a last word")
    git(host, "push", "-q", "--no-verify", "origin", "main"); git(a, "fetch", "-q", "origin", "main")
    assert mine not in said(a, "git", "log", "--format=%h", "origin/main").split()
    monkeypatch.setitem(ENV, "GIT_TRACE", str(tmp_path / "starts"))
    assert named(61) == {}
    monkeypatch.delitem(ENV, "GIT_TRACE")
    reads = [l for l in (tmp_path / "starts").read_text().splitlines() if "built-in: git log" in l and "refs/remotes/origin/main" in l]
    assert len(reads) == 1, "\n".join(reads)
    git(a, "update-ref", "refs/remotes/origin/main", trunk)
    assert len(named(61)) == 3
    git(a, "remote", "remove", "origin")
    assert named(61) == {}


P8B = os.path.join(os.path.dirname(os.path.dirname(P8)), "core", "_build", "install", "default", "bin", "p8b")


def test_the_coordinator_is_woken_for_the_cards_p8_status_names(tmp_path):
    """FLAG-8: p8b watch tells the coordinator of the same undelivered cards as p8 status, past the same limit, each once, and with
    them those that pass it within half of flow.card_minutes, in one wake."""
    a = designed(tmp_path, "store,orders,bills,till,shelf,rooms,desks", origin=True)
    for minutes, card, mark in ((200, "till", "taken_back"), (190, "shelf", "no_commit"), (180, "rooms", ""), (70, "store", ""), (61, "orders", ""),
                                (57, "bills", ""), (50, "desks", "")):
        with clock(-minutes):
            subprocess.run([sys.executable, "-c", CLOSED, card, "Ada", "dead%04x" % minutes, mark], cwd=a, check=True, env=dict(ENV, P8_CLOCK=os.environ["P8_CLOCK"]))
    git(a, "update-ref", "refs/remotes/origin/main", said(a, "git", "commit-tree", "HEAD^{tree}", "-m", "rooms: built\n\nCard: rooms").strip())

    def watched() -> list[str]:
        r = subprocess.run([P8B, "watch", "--for", "toby,coordinator", "--once", "--project", a], capture_output=True, text=True,
                           env=dict(ENV, P8_OFFLINE="1"), timeout=60)
        return [l for l in r.stdout.splitlines() if l.startswith("undelivered: ")]

    def status() -> list[str]:
        return [l.split()[4] for l in p8(a, "status").splitlines() if l.startswith("fault line") and "is done, and no commit on origin's trunk" in l]
    told = watched()
    assert sorted(l.split()[3] for l in told if ", past the 60 " in l) == status() == ["orders", "store"], told
    assert [l.split()[3] for l in told if ", soon past the 60 " in l] == ["bills"] and len(told) == 3, told
    assert any("carries it: dead0046 by Ada. It has waited 70 minutes" in l for l in told), told
    p8(a, "say", "note", "--agent", "Ada", "--to", "toby", "--text", "the board moves, and the watch starts again")
    assert watched() == [] and status() == ["orders", "store"]  # told of once, while the fault line stands until it is delivered
