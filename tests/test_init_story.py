"""Acceptance story for P8 Build itself: a new developer starts a project and an agent can work in it."""
import json, os, subprocess, sys

P8 = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools", "p8.py")


ENV = {k: v for k, v in os.environ.items() if k != "P8_OFFLINE"}  # the stories need a board that syncs


def p8(cwd, *args, ok=True):
    r = subprocess.run([sys.executable, P8, *args], cwd=cwd, capture_output=True, text=True, env=ENV)
    assert (r.returncode == 0) == ok, r.stdout + r.stderr
    return r.stdout


def test_a_new_project_is_ready_for_an_agent(tmp_path):
    """STORY-1: after init, an agent can claim a card, build inside its box, commit and close the card."""
    root = str(tmp_path / "demo")
    p8(str(tmp_path), "init", root, "--package", "demo", "--modules", "store,orders")
    subprocess.run(["git", "add", "-A"], cwd=root, check=True)
    subprocess.run(["git", "-c", "user.name=design", "-c", "user.email=design@p8.local", "commit", "-q", "-m", "design"], cwd=root, check=True)
    assert "open" in p8(root, "board")
    p8(root, "check")
    p8(root, "claim", "store", "--agent", "Ada")
    assert "occupied by Ada" in p8(root, "claim", "store", "--agent", "Bram", ok=False)
    p8(root, "done", "store", "--agent", "Ada", ok=False)  # nothing built yet, so the card stays open
    impl = os.path.join(root, "demo", "store", "_impl")
    os.makedirs(impl)
    with open(os.path.join(impl, "__init__.py"), "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    with open(os.path.join(root, "demo", "orders", "interface.py"), "a") as f:
        f.write("# an edit outside the box\n")
    p8(root, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")
    p8(root, "done", "store", "--agent", "Ada")
    assert "1 files committed by agents, 0 outside their box" in p8(root, "audit")
    dirty = subprocess.run(["git", "status", "--porcelain"], cwd=root, capture_output=True, text=True).stdout
    assert "demo/orders/interface.py" in dirty  # the edit outside the box was left out of the commit


def test_init_refuses_an_existing_project(tmp_path):
    """STORY-2: init never overwrites a project."""
    root = str(tmp_path / "demo")
    p8(str(tmp_path), "init", root, "--package", "demo", "--modules", "store")
    p8(str(tmp_path), "init", root, "--package", "demo", "--modules", "store", ok=False)


def _git(cwd, *args):
    subprocess.run(["git", "-c", "user.name=design", "-c", "user.email=design@p8.local", *args], cwd=cwd, check=True, capture_output=True)


def test_two_devices_share_one_board(tmp_path):
    """STORY-3: two clones see the same board through origin, and a card claimed on both goes to one of them."""
    origin, a, b = str(tmp_path / "origin.git"), str(tmp_path / "a"), str(tmp_path / "b")
    _git(str(tmp_path), "init", "-q", "--bare", "-b", "main", origin)
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store,orders")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    _git(a, "remote", "add", "origin", origin); _git(a, "push", "-q", "origin", "main")
    p8(a, "sync")
    _git(str(tmp_path), "clone", "-q", origin, b)
    assert "open" in p8(b, "board")  # a fresh clone reads the board with no setup
    offline = dict(ENV, P8_OFFLINE="1")
    for where, who in ((a, "Ada"), (b, "Bram")):  # both claim the same card before either has synced
        r = subprocess.run([sys.executable, P8, "claim", "store", "--agent", who], cwd=where, env=offline, capture_output=True, text=True)
        assert r.returncode == 0, r.stdout + r.stderr
    p8(a, "sync")
    assert "dropped" in p8(b, "sync")  # the second claim to reach origin loses and is told so
    board = p8(b, "board")
    assert "Ada" in board and "Bram" not in board
    assert "occupied by Ada" in p8(b, "claim", "store", "--agent", "Bram", ok=False)
    p8(b, "claim", "orders", "--agent", "Bram")
    assert "Bram" in p8(a, "board")


def test_settings_are_enforced(tmp_path):
    """STORY-4: a setting is a choice the team makes and the tool enforces, starting with pull requests."""
    origin, a = str(tmp_path / "origin.git"), str(tmp_path / "a")
    _git(str(tmp_path), "init", "-q", "--bare", "-b", "main", origin)
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store")
    assert "delivery.pull_requests = true" in p8(a, "settings")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    _git(a, "remote", "add", "origin", origin)
    _git(a, "push", "-q", "origin", "main")  # the first push creates main and is allowed
    with open(os.path.join(a, "README.md"), "a") as f:
        f.write("more\n")
    _git(a, "commit", "-q", "-am", "more")
    r = subprocess.run(["git", "push", "origin", "main"], cwd=a, capture_output=True, text=True)
    assert r.returncode != 0 and "pull request" in r.stderr
    adr = str(tmp_path / "adr.md")
    with open(adr, "w") as f:
        f.write("## Context\nwhy\n## Decision\nwhat\n## Consequences\n\n## Alternatives rejected\nnone\n")
    assert "Consequences" in subprocess.run([sys.executable, P8, "pr", "more", "--title", "ADR: more", "--body", adr], cwd=a, capture_output=True, text=True).stderr
    with open(adr, "w") as f:
        f.write("## Context\nwhy\n## Decision\nwhat\n## Consequences\nthis\n## Alternatives rejected\nnone\n")
    assert "not been verified" in subprocess.run([sys.executable, P8, "pr", "more", "--title", "ADR: more", "--body", adr], cwd=a, capture_output=True, text=True).stderr
    assert "verified in" in p8(a, "verify")
    assert "pushed pr/more" in p8(a, "pr", "more", "--title", "ADR: more", "--body", adr)
    p8(a, "set", "testing.local_budget_secs", "0", ok=False)  # a budget is a positive whole number
    p8(a, "set", "testing.mode", "sometimes", ok=False)  # not one of the choices
    assert 'testing.mode = "after-interfaces"' in p8(a, "settings")  # a refused value never reached the file
    p8(a, "set", "delivery.pull_requests", "false")
    _git(a, "commit", "-q", "-am", "settings")
    _git(a, "push", "-q", "origin", "main")  # allowed once a person has chosen it


def test_a_break_is_traced_to_its_commit(tmp_path):
    """STORY-5: when the tests break, the tool names the commit, the card and the agent that broke them."""
    a = str(tmp_path / "a")
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    p8(a, "claim", "store", "--agent", "Ada")
    impl = os.path.join(a, "demo", "store", "_impl", "__init__.py")
    os.makedirs(os.path.dirname(impl))
    for body, msg in (("def build() -> object:\n    return object()\n", "store: build"),
                      ("def build() -> object:\n    return object()\n\n\nX = 1\n", "store: harmless"),
                      ("def builder() -> object:\n    return object()\n", "store: renamed by mistake"),
                      ("def builder() -> object:\n    return object()\n\n\nY = 2\n", "store: later work")):
        with open(impl, "w") as f:
            f.write(body)
        p8(a, "commit", "store", "--agent", "Ada", "-m", msg)
    out = p8(a, "find-break", "--good", "HEAD~3")
    assert "store: renamed by mistake" in out and "Agent: Ada" in out and "Card: store" in out


def test_the_workspace_follows_a_rebased_pull_request(tmp_path):
    """STORY-6: after a pull request lands by rebase, the workspace follows main without touching a working file."""
    origin, a, host = str(tmp_path / "origin.git"), str(tmp_path / "a"), str(tmp_path / "host")
    _git(str(tmp_path), "init", "-q", "--bare", "-b", "main", origin)
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    _git(a, "remote", "add", "origin", origin); _git(a, "push", "-q", "origin", "main")

    def change(text, msg):
        with open(os.path.join(a, "README.md"), "a") as f:
            f.write(text)
        _git(a, "commit", "-q", "-am", msg)

    change("one\n", "first"); change("two\n", "second")
    adr = str(tmp_path / "adr.md")
    with open(adr, "w") as f:
        f.write("## Context\nc\n## Decision\nd\n## Consequences\ne\n## Alternatives rejected\nf\n")
    p8(a, "verify")
    p8(a, "pr", "work", "--title", "ADR: work", "--body", adr)
    change("three\n", "later, not yet delivered")
    with open(os.path.join(a, "unfinished.txt"), "w") as f:
        f.write("another agent's half-built file\n")
    # the host lands the pull request by rebase: the same changes as new commits with a new committer
    _git(str(tmp_path), "clone", "-q", origin, host)
    subprocess.run(["git", "-c", "user.name=host", "-c", "user.email=host@x", "pull", "-q", "--rebase", "origin", "pr/work"], cwd=host, check=True, capture_output=True)
    subprocess.run(["git", "-c", "user.name=host", "-c", "user.email=host@x", "commit", "-q", "--amend", "--no-edit", "--reset-author"], cwd=host, check=True, capture_output=True)
    subprocess.run(["git", "push", "-q", "--no-verify", "origin", "main"], cwd=host, check=True, capture_output=True)
    assert "1 local commits replayed" in p8(a, "follow")
    log = subprocess.run(["git", "log", "--format=%s"], cwd=a, capture_output=True, text=True).stdout.split("\n")
    assert log[:3] == ["later, not yet delivered", "second", "first"]
    body = subprocess.run(["git", "log", "-1", "--format=%B", "HEAD~1"], cwd=a, capture_output=True, text=True).stdout
    assert "Decision: work" in body and "## Alternatives rejected" in body  # the decision is in Git, on the last commit
    assert subprocess.run(["git", "merge-base", "--is-ancestor", "origin/main", "HEAD"], cwd=a).returncode == 0
    status = subprocess.run(["git", "status", "--porcelain"], cwd=a, capture_output=True, text=True).stdout
    assert status.strip() == "?? unfinished.txt"  # nothing else in the shared directory moved


def _project(tmp_path):
    """A committed design with two modules, and Ada on the card store."""
    a = str(tmp_path / "a")
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store,orders")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    p8(a, "claim", "store", "--agent", "Ada")
    os.makedirs(os.path.join(a, "demo", "store", "_impl"))
    return a


def _run(cwd, *args):
    return subprocess.run([sys.executable, P8, *args], cwd=cwd, capture_output=True, text=True, env=ENV)


def _schematic(a, change):
    path = os.path.join(a, ".p8", "schematic.json")
    with open(path) as f:
        s = json.load(f)
    change(s)
    with open(path, "w") as f:
        json.dump(s, f, indent=2)


def test_every_file_belongs_to_one_module(tmp_path):
    """SRF-5: p8 check fails when a tracked file belongs to no module or to more than one."""
    a = _project(tmp_path)
    p8(a, "check")  # a new project has no hole and no pattern
    assert "module store, card store, held by Ada" in p8(a, "who", "demo/store/_impl/__init__.py")
    assert "a hole in the schematic" in p8(a, "who", "notes.txt")
    with open(os.path.join(a, "notes.txt"), "w") as f:
        f.write("a file the schematic does not know\n")
    _git(a, "add", "notes.txt")
    assert "notes.txt: in no module" in p8(a, "check", ok=False)
    _schematic(a, lambda s: s["modules"][0]["files"].append("notes.txt"))
    p8(a, "check")
    _schematic(a, lambda s: s["modules"][1]["files"].append("notes.txt"))
    assert "notes.txt: in more than one module (store and orders)" in p8(a, "check", ok=False)
    _schematic(a, lambda s: s["modules"][1].update(files=[], homes=["demo/orders", "tests/orders", "docs/*"]))
    assert "module orders owns by a pattern (docs/*)" in p8(a, "check", ok=False)  # SRF-9
    _schematic(a, lambda s: (s["modules"][1].update(homes=["demo/orders", "tests/orders"]), s["cards"][1].update(box=["demo/orders/_impl/*"])))
    assert "card orders has a box written by hand" in p8(a, "check", ok=False)  # SRF-9


def test_a_box_grows_only_by_a_recorded_extension(tmp_path):
    """SRF-1: an agent grows its box only with p8 extend, which is granted at once when no other card in play holds that surface."""
    a = str(tmp_path / "a")
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store,orders,api")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "claim", "orders", "--agent", "Bram")
    out = p8(a, "extend", "store", "api", "--agent", "Ada", "--why", "the store needs a route to seed it")
    assert "demo/api/" in out and "tests/api/" in out  # granted at once, and the box is the modules' homes
    assert "module api, card store, held by Ada" in p8(a, "who", "demo/api/_impl/__init__.py")
    r = _run(a, "extend", "store", "orders", "--agent", "Ada", "--why", "wanted to fix orders")
    assert r.returncode == 3 and "occupied by Bram: ask them on the bus or work elsewhere" in r.stdout
    r = _run(a, "extend", "store", "demo/api/x.py", "--agent", "Ada", "--why", "a path is not a module")
    assert r.returncode == 1 and "takes a module, never a path" in r.stderr  # SRF-9
    p8(a, "init-board")
    assert "held by Ada" in p8(a, "who", "demo/api/_impl/__init__.py")  # an extension outlives a reading of the schematic
    assert "Boxes drawn too small: 2" in p8(a, "retro")  # SRF-2: granted or refused, every extension is counted
    assert '"surface_extensions": 2' in p8(a, "export-board")


def test_delta_shows_where_every_changed_file_falls(tmp_path):
    """SRF-8: p8 delta shows every changed file with the module and card it falls under."""
    a = str(tmp_path / "a")
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", "store,orders,api")
    _git(a, "add", "-A"); _git(a, "commit", "-q", "-m", "design")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "claim", "orders", "--agent", "Bram")
    assert _run(a, "delta", "--agent", "Ada").returncode == 0  # nothing changed, nothing in the way
    for path, text in (("tests/store/__init__.py", "# changed\n"), ("tests/orders/__init__.py", "# changed\n"),
                       ("demo/api/interface.py", "# changed\n"), ("notes.txt", "a hole\n"), ("tests/store/words.txt", "new\n")):
        with open(os.path.join(a, path), "a") as f:
            f.write(text)
    r = _run(a, "delta", "--agent", "Ada")
    groups = r.stdout.split("\n")
    assert r.returncode == 1, r.stdout + r.stderr
    assert groups[groups.index("inside your surface, will be committed: 1") + 1] == "  tests/store/__init__.py  module store, card store (Ada)"
    assert groups[groups.index("inside another card's surface: 1") + 1] == "  tests/orders/__init__.py  module orders, card orders (Bram)"
    assert groups[groups.index("inside a module nobody holds, extend to take it: 1") + 1] == "  demo/api/interface.py  module contracts, no card"  # a contract is no builder's
    assert groups[groups.index("in no module, a hole in the schematic: 1") + 1] == "  notes.txt  module -, no card"
    assert groups[groups.index("inside your surface and new, so the last commit does not have them: 1") + 1] == "  tests/store/words.txt  module store, card store (Ada)"
    everyone = _run(a, "delta")
    assert everyone.returncode == 1 and "inside another card's surface: 3" in everyone.stdout


def _head(a):
    return subprocess.run(["git", "rev-parse", "HEAD"], cwd=a, capture_output=True, text=True).stdout


def test_a_commit_is_not_silent_about_files_nobody_holds(tmp_path):
    """P8-9: p8 commit refuses to commit while changed files sit in no box, unless told to leave them."""
    a = _project(tmp_path)
    with open(os.path.join(a, "demo", "store", "_impl", "__init__.py"), "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    with open(os.path.join(a, "demo", "orders", "interface.py"), "a") as f:
        f.write("# a change in a module nobody holds\n")
    with open(os.path.join(a, "notes.txt"), "w") as f:
        f.write("a new file in no module\n")
    head = _head(a)
    r = _run(a, "commit", "store", "--agent", "Ada", "-m", "store: build")
    assert r.returncode == 4, r.stdout + r.stderr
    assert "notes.txt: in no box, not committed" in r.stdout and "p8 need .p8/schematic.json --agent Ada" in r.stdout
    assert 'extend your box with: p8 extend store contracts --agent Ada --why "..."' in r.stdout
    assert _head(a) == head  # nothing was committed
    out = p8(a, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")
    assert "notes.txt: in no box, not committed" in out and out.splitlines()[-1].startswith("committed")
    status = subprocess.run(["git", "status", "--porcelain"], cwd=a, capture_output=True, text=True).stdout
    assert "?? notes.txt" in status and "demo/orders/interface.py" in status  # SRF-7: the hole was committed by nobody


def test_a_commit_that_fails_from_a_clean_copy_is_taken_back(tmp_path):
    """BLD-7: every commit made through the tool is built and tested from a clean copy of itself, and is taken back if that fails."""
    a = _project(tmp_path)
    impl = os.path.join(a, "demo", "store", "_impl", "__init__.py")
    body = 'import os\n\nWORDS = open(os.path.join(os.path.dirname(__file__), "..", "..", "words.txt")).read()\n\n\ndef build() -> object:\n    return object()\n'
    with open(impl, "w") as f:
        f.write(body)
    with open(os.path.join(a, "demo", "words.txt"), "w") as f:
        f.write("the build needs this file, and it is in no module\n")
    assert subprocess.run([sys.executable, "-m", "pytest", "-q", "tests"], cwd=a, capture_output=True).returncode == 0  # the working folder builds
    head = _head(a)
    r = _run(a, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")
    assert r.returncode == 5, r.stdout + r.stderr
    assert "FileNotFoundError" in r.stdout and "was taken back" in r.stdout
    assert _head(a) == head
    assert open(impl).read() == body and os.path.exists(os.path.join(a, "demo", "words.txt"))  # nothing was lost
    os.rename(os.path.join(a, "demo", "words.txt"), os.path.join(a, "demo", "store", "_impl", "words.txt"))
    with open(impl, "w") as f:
        f.write(body.replace('"..", "..", "words.txt"', '"words.txt"'))
    assert p8(a, "commit", "store", "--agent", "Ada", "-m", "store: build").splitlines()[-1].startswith("committed")  # whole, it passes from a clean copy
    adr = str(tmp_path / "adr.md")
    with open(adr, "w") as f:
        f.write("## Context\nc\n## Decision\nd\n## Consequences\ne\n## Alternatives rejected\nf\n")
    assert "pr/x" in p8(a, "pr", "x", "--title", "ADR: x", "--body", adr)  # the commit was verified when it was made, so it can be delivered
    p8(a, "set", "verify.commands", '["false"]')
    _git(a, "commit", "-q", "-m", "settings", ".p8/config.json")
    assert "`false` fails on the committed work" in _run(a, "verify").stderr  # SET-6: the project says what verification runs
