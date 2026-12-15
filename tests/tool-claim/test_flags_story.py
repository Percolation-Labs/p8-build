# covers: tool-claim, tool-export
"""The story of flags: the board itself says what waits on someone, so no flag depends on a person remembering it."""
import json, os, subprocess

from story_kit import ENV, clock, designed, git, head, more, p8, put, run, schematic


def the_board_raises_every_flag_itself(tmp_path, monkeypatch):
    """FLAG-2: p8 status prints a fault line for every card in hand past flow.card_minutes, every need unclaimed past them and every open
    card free to take past them that nobody has, except a founding card whose turn has not come: of the founding cards only the first that is not done can be one.
    FLAG-11: they print what p8b waits --faults judges, one line also for files edited in place.
    With FLAG-10 and DONE-3: an event answers the trunk commit whose hash it names, or the one p8 follow or a host that lands a pull request
    by rebase made again with the same change, matched by Git's patch id, never one made in the same second, so p8 done refuses a commit by hand.
    FLAG-5: a board event that moves neither the shared folder nor the trunk reads neither: its state file takes the fault lines of the
    folder from the last read here at the same trunk commit and index, and p8 status or the next event that moves the folder reads it again."""
    a = designed(tmp_path, "store,orders,api", origin=True)
    schematic(a, lambda s: s["arrows"].append(["api", "orders"]))
    git(a, "commit", "-q", "-am", "the api uses orders")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a total on an order")
    p8(a, "need", "tests/api/__init__.py", "--agent", "Ada", "--why", "a route")
    p8(a, "claim", "api", "--agent", "Bram")
    now = [l for l in p8(a, "status", "--cards").splitlines() if l.startswith("fault line")]
    assert now == []  # nothing is late yet, and a card opened a moment ago waits for nobody
    with clock(30):
        later = [l for l in p8(a, "status", "--cards").splitlines() if l.startswith("fault line")]  # the same board, half an hour on
    assert "fault line: the card store has been in the hands of Ada for 30 minutes, past the 10 of flow.card_minutes. Cut it smaller, or record what blocks it with p8 need." in later
    assert "fault line: the card orders is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park." in later
    assert ("fault line: 1 need on demo/orders/interface.py, in the module contracts, which nobody holds, unclaimed for 30 minutes, past the 10 of "
            "flow.card_minutes. Asked by Ada. Take it: p8 needs --take demo/orders/interface.py --agent <you>") in later
    assert any(l.startswith("fault line: 1 need on tests/api/__init__.py, in the module api, where card api (Bram) works, unclaimed for 30 minutes") for l in later)
    p8(a, "needs", "--take", "tests/api/__init__.py", "--agent", "Bram")  # a need that was taken is no longer a flag
    with clock(30):
        later = [l for l in p8(a, "status", "--cards").splitlines() if l.startswith("fault line")]
    assert len(later) == 5 and not any("tests/api/__init__.py" in l for l in later)
    p8(a, "claim", "store", "--module", "contracts", "--agent", "Ada", "--why", "an order gets a total")
    put(a, "store", "Ada", {**more(a, "demo/orders/interface.py", "# changed\n"), **more(a, "demo/store/interface.py", "# changed\n")})
    p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "orders: an order has a total")
    p8(a, "claim", "orders", "--agent", "Dov")
    for module, who in (("orders", "Dov"), ("api", "Bram")):
        put(a, module, who, {"demo/%s/_impl/__init__.py" % module: "def build() -> object:\n    return object()\n"})
        p8(a, "commit", module, "--agent", who, "--no-verify", "--leave-unowned", "-m", module + ": built")
    # FLAG-10: the record is matched to the trunk by hash: a hand commit in the very second of the p8 commit before it is still unverified
    second = subprocess.run(["git", "log", "-1", "--format=@%ct", "HEAD"], cwd=a, capture_output=True, text=True).stdout.strip()  # orders: built, by p8
    with open(os.path.join(a, "demo", "orders", "_impl", "__init__.py"), "a") as f:
        f.write("# by hand, in the same second\n")
    subprocess.run(["git", "-c", "user.name=Dov", "-c", "user.email=Dov@p8.local", "commit", "-q", "-am", "orders: by hand again\n\nCard: orders"],
                   cwd=a, check=True, env=dict(ENV, GIT_COMMITTER_DATE=second, GIT_AUTHOR_DATE=second))
    same = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=a, capture_output=True, text=True).stdout.strip()
    r = run(a, "done", "orders", "--agent", "Dov")
    assert r.returncode == 1 and "holds no verification of %s, the last commit of the card orders" % same in r.stderr, r.stdout + r.stderr
    # p8 follow replays every local commit under a new hash: the one by hand is named by its new one, and by nothing else
    git(str(tmp_path), "clone", "-q", os.path.join(str(tmp_path), "origin.git"), "host")
    with open(os.path.join(str(tmp_path), "host", "README.md"), "a") as f:
        f.write("landed on origin meanwhile\n")
    git(os.path.join(str(tmp_path), "host"), "commit", "-q", "-am", "notes")
    git(os.path.join(str(tmp_path), "host"), "push", "-q", "--no-verify", "origin", "main")
    assert "local commits replayed" in p8(a, "follow")
    again = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=a, capture_output=True, text=True).stdout.strip()
    r = run(a, "done", "orders", "--agent", "Dov")
    assert again != same and r.returncode == 1 and "holds no verification of %s, the last commit of the card orders" % again in r.stderr, r.stdout + r.stderr
    p8(a, "verify", "--agent", "Dov"); p8(a, "done", "orders", "--agent", "Dov")  # verified after the replay, so the card closes
    # the host lands a pull request by rebase: the same change under a new hash, which p8 done matches to what p8 commit verified
    git(a, "push", "-q", "--no-verify", "origin", "main")  # what came before is delivered, so only this commit waits for the host
    put(a, "store", "Ada", {"demo/store/_impl/rows.py": "ROWS: list[str] = []\n"})
    p8(a, "commit", "store", "--agent", "Ada", "-m", "store: verified")
    host = os.path.join(str(tmp_path), "host")
    git(host, "pull", "-q", "--no-rebase"); git(host, "fetch", "-q", a, "main")
    git(host, "-c", "user.name=Cy", "-c", "user.email=Cy@p8.local", "cherry-pick", "FETCH_HEAD")
    git(host, "push", "-q", "--no-verify", "origin", "main")
    mine = head(a); p8(a, "follow")
    r = run(a, "done", "store", "--agent", "Ada")
    assert head(a) != mine and "p8: contract tests did not all run (1 skipped" in r.stderr, r.stdout + r.stderr  # past the record, to its skipped test
    # FLAG-5: an edit by hand is read by p8 status, and a say made before that read is not paid for with one
    p8(a, "status")
    with open(os.path.join(a, "README.md"), "a") as f:
        f.write("by hand\n")
    monkeypatch.setenv("GIT_TRACE", str(tmp_path / "starts"))
    p8(a, "say", "note", "--agent", "Ada", "--text", "the folder is not read for this")
    monkeypatch.delenv("GIT_TRACE")
    starts = [l.split("git ", 1)[1].split() for l in (tmp_path / "starts").read_text().splitlines() if "built-in: git " in l]
    assert not {"status", "ls-files"} & {s[0] for s in starts}, starts
    assert all("--stdin" in s and "--stdin-paths" not in s for s in starts if s[0] == "hash-object"), starts
    path = next(p for p in subprocess.run(["git", "ls-tree", "-r", "--name-only", "p8-board"], cwd=a, capture_output=True, text=True).stdout.split() if p.endswith("/state.json"))
    faults = lambda: json.loads(subprocess.run(["git", "show", "p8-board:" + path], cwd=a, capture_output=True, text=True).stdout)["faults"]
    assert not any("edited in place" in l for l in faults())  # as the folder was read before the edit
    assert "fault line: 1 files of the module project were edited in place in the shared folder and never put: README.md." in p8(a, "status")
    p8(a, "say", "note", "--agent", "Ada", "--text", "the read p8 status made is kept")
    assert any(l.startswith("fault line: 1 files of the module project were edited in place") for l in faults())
