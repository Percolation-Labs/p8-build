# covers: tool-claim, tool-export
"""The story of flags: the board itself says what waits on someone, so no flag depends on a person remembering it."""
import json, os, runpy, subprocess, sys

from story_kit import ENV, P8, clock, designed, git, more, p8, put, run, schematic

LATER = ("import sys, time; sys.path.insert(0, %r); from p8lib.record import all_cards; from p8lib.record.needs import needs; "
         "from p8lib.claim.flags import flags; print('\\n'.join(flags(all_cards(), needs(), time.time() + 1800)))" % os.path.dirname(P8))

TURNS = ("import sys; sys.path.insert(0, %r); from p8lib.gitio import schematic; from p8lib.claim.flags import flags\n"
         "new = {c['id']: {**c, 'status': 'open'} for c in schematic()['cards']}\n"
         "def idle(**now): print(*[l.split()[4] for l in flags({k: {**c, 'status': now.get(k, 'open')} for k, c in new.items()}, [], 9e9) if 'in nobody' in l])\n"
         "idle(); idle(**{'1-brief': 'doing', 'till': 'done'}); idle(**{'1-brief': 'done'})" % os.path.dirname(P8))


def test_the_board_raises_every_flag_itself(tmp_path, monkeypatch):
    """FLAG-2: p8 board and p8 status print a fault line for every card in hand past flow.card_minutes, every need unclaimed past them and every open
    card free to take past them that nobody has, except a founding card whose turn has not come: of the founding cards only the first that is not done can be one.
    FLAG-3: they print one for each trunk commit of a card not done that the record holds no event of.
    With FLAG-4 and DONE-3: an event answers the trunk commit whose hash it names, or the one p8 follow made again with the same change,
    never one made in the same second, so a commit by hand is named and p8 done refuses it.
    FLAG-5: a board event that moves neither the shared folder nor the trunk reads neither: its state file takes the fault lines of the
    folder from the last read here at the same trunk commit and index, and p8 status, p8 board or the next event that moves the folder reads it again.
    With JOIN-2, merged here because both catch work that waits with nobody on it: a changed contract opens the card of the join, once what it joins is built."""
    a = designed(tmp_path, "store,orders,api", origin=True)
    schematic(a, lambda s: s["arrows"].append(["api", "orders"]))
    git(a, "commit", "-q", "-am", "the api uses orders")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a total on an order")
    p8(a, "need", "tests/api/__init__.py", "--agent", "Ada", "--why", "a route")
    p8(a, "claim", "api", "--agent", "Bram")
    now = [l for l in p8(a, "board").splitlines() if l.startswith("fault line")]
    assert now == []  # nothing is late yet, and a card opened a moment ago waits for nobody
    later = subprocess.run([sys.executable, "-c", LATER], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()  # the same board, half an hour on
    assert "fault line: the card store has been in the hands of Ada for 30 minutes, past the 10 of flow.card_minutes. Cut it smaller, or record what blocks it with p8 need." in later
    assert "fault line: the card orders is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park." in later
    assert ("fault line: 1 need on demo/orders/interface.py, in the module contracts, which nobody holds, unclaimed for 30 minutes, past the 10 of "
            "flow.card_minutes. Asked by Ada. Take it: p8 take demo/orders/interface.py --agent <you>") in later
    assert any(l.startswith("fault line: 1 need on tests/api/__init__.py, in the module api, where card api (Bram) works, unclaimed for 30 minutes") for l in later)
    p8(a, "take", "tests/api/__init__.py", "--agent", "Bram")  # a need that was taken is no longer a flag
    later = subprocess.run([sys.executable, "-c", LATER], cwd=a, capture_output=True, text=True, env=ENV).stdout.splitlines()
    assert len(later) == 4 and not any("tests/api/__init__.py" in l for l in later)
    p8(a, "extend", "store", "contracts", "--agent", "Ada", "--why", "an order gets a total")
    put(a, "store", "Ada", {**more(a, "demo/orders/interface.py", "# changed\n"), **more(a, "demo/store/interface.py", "# changed\n")})
    out = p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "orders: an order has a total")
    # JOIN-2: neither orders nor the api that uses it is built, so there is nothing to join and no card nobody could close
    assert "no join card yet, because these are not built: api, orders." in out and "join-orders" not in p8(a, "board")
    p8(a, "claim", "orders", "--agent", "Dov")
    for module, who in (("orders", "Dov"), ("api", "Bram")):
        put(a, module, who, {"demo/%s/_impl/__init__.py" % module: "def build() -> object:\n    return object()\n"})
        out = p8(a, "commit", module, "--agent", who, "--no-verify", "--leave-unowned", "-m", module + ": built")
        assert ("opened card join-orders" in out) == (module == "api"), out  # the commit that built the last of them
    # a commit that changes a contract other modules use finds the card for the module that wires them, or opens it
    assert "opened card join-orders: orders and what uses it are built, and the join app wires them. Put an agent on it: p8 claim join-orders --agent <agent>" in out
    board = p8(a, "board")
    assert "The app wires a contract to its users: orders is used by api" in board  # store's contract has no user, so it joins nothing
    with clock(11):
        assert "fault line: the card join-orders is open and in nobody's hands." in p8(a, "board")
    put(a, "store", "Ada", more(a, "demo/orders/interface.py", "# changed again\n"))
    out = p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "orders: the total is in pence")
    assert "The join app is on card join-orders, open, so put an agent on it." in out and "join-orders-2" not in p8(a, "board")
    # FLAG-3: a commit on the trunk that the record never heard of, made outside p8 commit, is a fault line until the record holds it
    with open(os.path.join(a, "demo", "orders", "_impl", "__init__.py"), "a") as f:
        f.write("# by hand\n")
    git(a, "commit", "-q", "-am", "orders: by hand\n\nCard: orders")
    hand = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=a, capture_output=True, text=True).stdout.strip()
    assert ("fault line: the trunk commit %s carries Card: orders and the record holds no event of it, so it was made outside p8 commit or by one "
            "stopped before it was recorded. Its holder verifies it so the record holds it: p8 verify --agent Dov" % hand) in p8(a, "status")
    # the record is matched to the trunk by hash: a hand commit in the very second of the p8 commit before it is still unrecorded and unverified
    p8(a, "verify", "--agent", "Dov")
    assert "fault line: the trunk commit" not in p8(a, "status")  # the verification holds every commit up to it, the hand commit too
    second = subprocess.run(["git", "log", "-1", "--format=@%ct", "HEAD~1"], cwd=a, capture_output=True, text=True).stdout.strip()  # orders: built, by p8
    with open(os.path.join(a, "demo", "orders", "_impl", "__init__.py"), "a") as f:
        f.write("# by hand, in the same second\n")
    subprocess.run(["git", "-c", "user.name=Dov", "-c", "user.email=Dov@p8.local", "commit", "-q", "-am", "orders: by hand again\n\nCard: orders"],
                   cwd=a, check=True, env=dict(ENV, GIT_COMMITTER_DATE=second, GIT_AUTHOR_DATE=second))
    same = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=a, capture_output=True, text=True).stdout.strip()
    assert "fault line: the trunk commit %s carries Card: orders" % same in p8(a, "status")
    r = run(a, "done", "orders", "--agent", "Dov")
    assert r.returncode == 1 and "holds no verification of %s, the last commit of the card orders" % same in r.stderr, r.stdout + r.stderr
    # p8 follow replays every local commit under a new hash: each is still matched to its event, and the one by hand still is not
    git(str(tmp_path), "clone", "-q", os.path.join(str(tmp_path), "origin.git"), "host")
    with open(os.path.join(str(tmp_path), "host", "README.md"), "a") as f:
        f.write("landed on origin meanwhile\n")
    git(os.path.join(str(tmp_path), "host"), "commit", "-q", "-am", "notes")
    git(os.path.join(str(tmp_path), "host"), "push", "-q", "--no-verify", "origin", "main")
    assert "local commits replayed" in p8(a, "follow")
    again = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=a, capture_output=True, text=True).stdout.strip()
    assert again != same and [l for l in p8(a, "status").splitlines() if l.startswith("fault line: the trunk commit")] == [
        "fault line: the trunk commit %s carries Card: orders and the record holds no event of it, so it was made outside p8 commit or by one "
        "stopped before it was recorded. Its holder verifies it so the record holds it: p8 verify --agent Dov" % again]
    p8(a, "verify", "--agent", "Dov"); p8(a, "done", "orders", "--agent", "Dov")  # verified after the replay, so the card closes
    # FLAG-5: an edit by hand is read by p8 status, and a say made before that read is not paid for with one
    p8(a, "status")
    with open(os.path.join(a, "README.md"), "a") as f:
        f.write("by hand\n")
    monkeypatch.setenv("GIT_TRACE", str(tmp_path / "starts"))
    p8(a, "say", "note", "--agent", "Ada", "--text", "the folder is not read for this")
    monkeypatch.delenv("GIT_TRACE")
    starts = [l.split("git ", 1)[1].split()[0] for l in (tmp_path / "starts").read_text().splitlines() if "built-in: git " in l]
    assert not {"status", "ls-files", "hash-object"} & set(starts), starts
    path = next(p for p in subprocess.run(["git", "ls-tree", "-r", "--name-only", "p8-board"], cwd=a, capture_output=True, text=True).stdout.split() if p.endswith("/state.json"))
    faults = lambda: json.loads(subprocess.run(["git", "show", "p8-board:" + path], cwd=a, capture_output=True, text=True).stdout)["faults"]
    assert not any("edited in place" in l for l in faults())  # as the folder was read before the edit
    assert "fault line: 1 files of the module project were edited in place in the shared folder and never put: README.md." in p8(a, "status")
    p8(a, "say", "note", "--agent", "Ada", "--text", "the read p8 status made is kept")
    assert any(l.startswith("fault line: 1 files of the module project were edited in place") for l in faults())
    # the seven founding cards and a building card: all open, then with the first in hand, then with the first done
    founding = runpy.run_path(os.path.join(os.path.dirname(P8), "p8_founding.py"))["founding_cards"]()
    schematic(a, lambda s: s.update(cards=founding + [{"id": "till", "title": "Build the till", "surface": ["app"]}]))
    turns = subprocess.run([sys.executable, "-c", TURNS], cwd=a, capture_output=True, text=True, env=ENV)
    assert turns.stdout.splitlines() == ["1-brief till", "", "2-settings till"], turns.stderr
