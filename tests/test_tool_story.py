# covers: tool-stories, cli, tool, tool-check, tool-claim, tool-clauses, tool-delivery, tool-gitio, tool-record, tool-settings
"""The story of the whole tool: a new developer starts a project and an agent can work in it."""
import ast, json, os, re, shutil, subprocess, sys
from pathlib import Path

from story_kit import ENV, P8, designed, git, p8, put, run, schematic, status


def settings_written(root: str) -> dict[str, str]:
    """Every setting in the file p8 init wrote, with its value as JSON."""
    with open(os.path.join(root, ".p8", "config.json")) as f:
        return {"%s.%s" % (group, name): json.dumps(value) for group, held in json.load(f).items() for name, value in held.items()}


def settings_stated(root: str) -> dict[str, str]:
    """Every setting p8 settings lists, with its value as JSON, and the same when the project's settings file is away."""
    def listed() -> dict[str, str]:
        return {key: json.dumps(json.loads(value)) for key, value in re.findall(r"^(\S+) = (.*)$", p8(root, "settings"), re.M)}
    config = os.path.join(root, ".p8", "config.json")
    shown = listed()
    os.rename(config, config + ".away")
    try:
        assert listed() == shown  # the file holds each default the core states
    finally:
        os.rename(config + ".away", config)
    return shown


OLDER = ("import sys; sys.path.insert(0, %r); from p8lib.record import event; "
         "event('mode', agent='watchdog', mode='strict', why='2 escapes'); "
         "event('escape', agent='watchdog', commit='0123abc', card=None, culprit=None, build='0123abc'); "
         "event('decision', agent='Ada', what='a shelf is a list', why='it is the simplest'); event('retro', items=1)" % os.path.dirname(P8))


def an_older_board(root: str) -> None:
    """What an older p8 left behind: events of the kinds it wrote, and a trunk build that failed long ago."""
    subprocess.run([sys.executable, "-c", OLDER], cwd=root, check=True, env=ENV)
    red = json.dumps({"kind": "build", "project": "a", "commit": "0123abcd", "t": 1.0, "broke": True}, separators=(",", ":"))
    tree = subprocess.run(["git", "commit-tree", "HEAD^{tree}", "-m", "build", "-m", red], cwd=root, check=True, capture_output=True, text=True).stdout.strip()
    git(root, "update-ref", "refs/heads/p8-builds", tree)


def test_a_new_project_is_ready_for_an_agent(tmp_path):
    """STORY-1, STORY-2: after init, which never overwrites a project, an agent can claim a card, build inside its box, commit and close the card.
    SET-15: it starts with every setting at the default p8 settings states.
    SET-14: so a commit refuses a file edited in place, and takes the same file once it is put.
    SET-16: a commit owes its surface whatever an older p8 left on the board or in .p8/config.json, verify.mode and verify.commands among them, and p8 status still shows a red trunk.
    P8-25: p8 decide records nothing and names p8 say note, and a decision an older p8 recorded still reads."""
    root = designed(tmp_path, "store,orders")
    an_older_board(root)
    assert settings_written(root) == settings_stated(root)  # SET-15: a setting p8 settings leaves out is a difference too
    again = run(str(tmp_path), "init", root, "--package", "demo", "--modules", "store,orders")
    assert again.returncode != 0 and "is already a project" in again.stderr  # STORY-2: refused by the rule, not by a crash
    assert "open" in p8(root, "status", "--cards")
    p8(root, "check")
    p8(root, "claim", "store", "--agent", "Ada")
    assert "occupied by Ada" in p8(root, "claim", "store", "--agent", "Bram", ok=False)
    p8(root, "done", "store", "--agent", "Ada", ok=False)  # nothing built yet, so the card stays open
    impl = os.path.join(root, "demo", "store", "_impl", "__init__.py")
    os.makedirs(os.path.dirname(impl))
    with open(impl, "w") as f:
        f.write("def build() -> object:\n    return (")  # half an edit, made in the folder everyone shares
    with open(os.path.join(root, "demo", "orders", "interface.py"), "a") as f:
        f.write("# an edit outside the box\n")
    half = run(root, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")  # SET-14: no setting was changed first
    assert half.returncode == 4 and "demo/store/_impl/__init__.py: edited in place in the shared folder, never put, not committed" in half.stdout
    os.remove(impl)
    put(root, "store", "Ada", {"demo/store/_impl/__init__.py": "def build() -> object:\n    return object()\n"})
    with open(os.path.join(root, ".p8", "config.json")) as f:
        kept = json.load(f)
    with open(os.path.join(root, ".p8", "config.json"), "w") as f:
        json.dump(dict(kept, watchdog={"escapes": 1, "window_hours": 24, "red_minutes": 1}, verify={"mode": "strict", "commands": ["false"]}), f)  # SET-16: settings an older p8 wrote are passed over
    p8(root, "commit", "store", "--agent", "Ada", "-m", "store: build", "--leave-unowned")
    assert '"mode": "surface"' in p8(root, "hear", "--kind", "verified", "--last", "1")  # SET-16: the surface, not the mode a board event or an old setting names
    said = p8(root, "status")
    assert "the last trunk build, of 0123abcd, failed" in said and "escape" not in said and "watchdog" not in said
    p8(root, "done", "store", "--agent", "Ada")
    old = run(root, "decide", "--agent", "Ada", "--what", "a shelf is a list", "--why", "it is the simplest")
    assert old.returncode == 1 and "p8 say note" in old.stderr and "a shelf is a list" in p8(root, "hear", "--kind", "decision")  # P8-25: the one an older p8 recorded still reads
    assert "demo/orders/interface.py" in status(root)


def test_a_project_from_a_name_alone_is_founded_by_its_cards(tmp_path, monkeypatch):
    """FND-3: p8 init --modules adds the modules at the fourth card and not before, so the card finds its work and can be closed.
    With FND-10: no sentence a newcomer reads counts the founding cards.
    With INIT-7: an old Python is refused before anything is written.
    With INIT-6: work that was in the folder before stays out of the first commit.
    With FND-11: the last card says how to cut one that waits.
    With FND-12: p8 init . --accept NAME in a fresh repository founds the project in one step and says in a sentence what
    comes before the acceptance, never a traceback; on a project with its modules it puts the acceptance on the record."""
    fresh = os.path.join(str(tmp_path), "b")
    os.makedirs(fresh); git(fresh, "init", "-q")
    once = run(fresh, "init", ".", "--accept", "Ada")  # FND-12: a crash here fails the story, as it did before founding came first
    assert once.returncode == 1 and "project b is ready" in once.stdout and "before 6-acceptance come first" in once.stderr
    root = os.path.join(str(tmp_path), "a")
    ast.parse(open(P8).read(), feature_version=(3, 7))
    with monkeypatch.context() as old:
        old.setattr(sys, "version_info", (3, 9, 6, "final", 0))
        refused = run(str(tmp_path), "init", root)
    assert refused.returncode == 1 and "Python 3.9.6" in refused.stderr and "3.10 or newer" in refused.stderr and not os.path.exists(root)  # INIT-7
    designed(os.path.join(root, "other"))  # work that was in the folder before: a repository, a note, a test and a README
    theirs = ["README.md", "diary.txt", "tests/mine.py"]
    os.makedirs(os.path.join(root, "tests"))
    for f in theirs:
        with open(os.path.join(root, f), "w") as out:
            out.write("mine\n")
    said = p8(str(tmp_path), "init", root)
    assert status(root).splitlines() == ["?? README.md", "?? diary.txt", "?? other/", "?? tests/mine.py"]  # INIT-6
    assert "not committed, because it was here before: README.md, diary.txt, other/, tests/mine.py." in said
    shutil.rmtree(os.path.join(root, "other"))
    for f in theirs:
        os.remove(os.path.join(root, f))
    shown = said + p8(root, "init", "--help") + open(os.path.join(os.path.dirname(os.path.dirname(P8)), "core", "ci", "install.sh")).read()
    assert "founding cards" in shown and not re.search(r"\b(six|seven|\d+)\s+founding", shown)  # FND-10: the board is the one place that counts them
    early = run(root, "init", ".", "--modules", "store,orders")
    assert early.returncode == 1 and "p8 claim 4-schematic --agent <you>" in early.stderr and status(root) == ""
    p8(root, "claim", "4-schematic", "--agent", "Ada")
    assert "added 2 modules" in p8(root, "init", ".", "--modules", "store,orders")
    assert "edited in place" not in p8(root, "status", "--cards")  # TXN-11: what p8 init writes is put, whoever commits it
    assert "Signed off by Ada on" in p8(root, "init", ".", "--accept", "Ada")  # FND-12: the acceptance by name
    assert "Ada accepts the founding of a" in p8(root, "hear", "--agent", "Ada")  # is on the record as a message of its own kind
    git(root, "add", "-A"); git(root, "commit", "-q", "-m", "design")
    p8(root, "park", "4-schematic", "--open", "--agent", "Ada", "--why", "drawn")
    last = p8(root, "claim", "7-first-cards", "--agent", "Ada")
    assert "p8 cut <card>" in last and "--after <other>" in last and "p8 park <card> --on <other>" in last  # FND-11
    p8(root, "cut", "shelf", "--module", "store", "--title", "A shelf", "--surface", "store", "--agent", "Ada")
    p8(root, "done", "7-first-cards", "--agent", "Ada")  # FND-8: the cuts are its work, and no other commit is asked for
    assert status(root) == ""
    p8(root, "claim", "shelf", "--agent", "Bram")

def test_the_clauses_of_one_module_are_read_on_their_own(tmp_path):
    """LIST-1: p8 check --clauses with a module or a prefix prints only its clauses and the count for them, and an unknown name is refused with the names there are.
    P8-31: p8 check --clauses is what p8 clauses was, and p8 clauses answers with what to use.
    With LIST-2, a clause that no test names is marked as one and counted.
    CORE-42: p8 settings, which the core prints, and p8 set, which is the tool's, know each setting by one default and one list of choices."""
    root = designed(tmp_path, "store,orders")
    git(root, "commit", "--allow-empty", "-m", "design\n\nClause: STO-1: a row is read back\nClause: STO-2: rows are sorted\nClause: ORD-1: stock is reserved\nSupersedes: STO-2")
    with open(os.path.join(root, "tests", "orders", "test_orders.py"), "w") as f:
        f.write('# STO-1 is named here and tested nowhere\ndef test_orders() -> None:\n    """ORD-1: stock is reserved."""\n')
    assert p8(root, "check", "--clauses") == "ORD-1   stock is reserved\nSTO-1   a row is read back  [no test names it]\n2 live, 1 superseded, 1 named by no test\n"
    only = "STO-1   a row is read back  [no test names it]\n1 live, 1 superseded in STO, 1 named by no test\n"
    assert p8(root, "check", "--clauses", "STO") == p8(root, "check", "--clauses", "store") == only
    assert run(root, "clauses").stderr == "p8: there is no command clauses any more. Use: p8 check --clauses [module-or-prefix]\n"  # P8-31
    unknown = run(root, "check", "--clauses", "stock")
    assert unknown.returncode == 1 and unknown.stdout == ""
    assert "named stock" in unknown.stderr and "ORD, PRJ, STO" in unknown.stderr and "orders, project, store" in unknown.stderr
    config, listed = os.path.join(root, ".p8", "config.json"), p8(root, "settings")  # p8 init wrote every default of the tool
    os.remove(config)
    assert p8(root, "settings") == listed  # and these are the core's
    for key in re.findall(r"^(\S+) = ", listed, re.M):
        group, name = key.split(".")
        with open(config, "w") as f:
            json.dump({group: {name: [1]}}, f)  # no setting may be this
        shown, put_in = run(root, "settings"), run(root, "set", key, "[1]")
        assert shown.returncode == put_in.returncode == 1 and shown.stderr.split(" must be ")[1] == put_in.stderr.split(" must be ")[1], key


def test_the_real_git_is_found_past_the_stand_in(tmp_path, monkeypatch):
    """GIT-9: where /usr/bin/git only stands in for the real git, the tool puts the real one just before it on PATH and moves nothing else.
    With BRD-17: Git writes the board objects and trees, and the result is sound to Git. With P8-23: the version is told where there is no Git."""
    root, real = designed(tmp_path), tmp_path / "dev" / "usr" / "bin"
    real.mkdir(parents=True); (real / "git").write_text("")
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.gitio import past_the_stand_in as p; d = sys.argv[1:]; "
           "print(p('/mine:/usr/bin:/bin', d)); print(p('/mine:/usr/bin:/bin', ['/none'])); print(p('/mine:/bin', d))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask, "/none", str(tmp_path / "dev")], cwd=root, capture_output=True, text=True, env=ENV)
    assert said.stdout.splitlines() == ["/mine:%s:/usr/bin:/bin" % real, "/mine:/usr/bin:/bin", "/mine:/bin"], said.stderr
    p8(root, "claim", "store", "--agent", "Ada")
    monkeypatch.setenv("GIT_TRACE", str(tmp_path / "starts"))  # Git writes a line here for each start of itself
    p8(root, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a total")
    monkeypatch.delenv("GIT_TRACE")
    starts = [l.split("git ", 1)[1] for l in (tmp_path / "starts").read_text().splitlines() if "built-in: git " in l]
    assert all(any(s.startswith(command) for s in starts) for command in ("hash-object ", "mktree ", "update-ref ")), "\n".join(starts)
    git(root, "fsck", "--strict")
    told_anywhere(tmp_path / "far")


def told_anywhere(far: Path) -> None:
    """P8-23: p8 --version and p8b --version, placed as a release places them, tell the version beside them in a folder that is in no
    repository, with no Git, no network and no board."""
    home, empty = far / "libexec" / "p8", far / "empty"
    for folder in (empty, far / "bin", home / "core" / "bin"):
        folder.mkdir(parents=True)
    shutil.copytree(os.path.dirname(P8), home / "tools")
    shutil.copy2(os.path.join(os.path.dirname(os.path.dirname(P8)), "core", "_build", "install", "default", "bin", "p8b"), home / "core" / "bin" / "p8b")
    (far / "bin" / "p8b").symlink_to("../libexec/p8/core/bin/p8b")
    (home / "VERSION").write_text("9.8.7\n")
    for name, command in (("p8", [sys.executable, str(home / "tools" / "p8.py")]), ("p8b", [str(far / "bin" / "p8b")])):
        r = subprocess.run([*command, "--version"], cwd=empty, capture_output=True, text=True, env={"PATH": str(empty)})  # no Git is on this PATH
        assert (r.returncode, r.stdout, r.stderr) == (0, name + " 9.8.7\n", "")


def test_imports_follow_declared_homes_and_explicit_files(tmp_path):
    """CHK-24: Python imports use declared ownership without weakening arrows or interfaces."""
    root = designed(tmp_path, "store,orders")
    transport = os.path.join(root, "demo", "transport")
    os.makedirs(transport)
    source = os.path.join(transport, "handler.py")
    def design(s):
        next(m for m in s["modules"] if m["id"] == "orders")["homes"].append("demo/transport")
        s["arrows"] = [["orders", "store"]]
    schematic(root, design)
    with open(source, "w") as f:
        f.write("from demo.store.interface import Store\n")
    assert "module orders" in p8(root, "who", "demo/transport/handler.py")
    p8(root, "check")
    schematic(root, lambda s: s.update(arrows=[]))
    assert "no arrow orders -> store" in p8(root, "check", ok=False)
    schematic(root, lambda s: s.update(arrows=[["orders", "store"]]))
    with open(source, "w") as f:
        f.write("from demo.store._impl import build\n")
    assert "reaches behind the interface of store" in p8(root, "check", ok=False)
    with open(source, "w") as f:
        f.write("from demo.store._impl.hidden.interface import Secret\n")
    assert "reaches behind the interface of store" in p8(root, "check", ok=False)
    schematic(root, lambda s: next(m for m in s["modules"] if m["id"] == "store")["files"].append("demo/transport/handler.py"))
    assert "module store" in p8(root, "who", "demo/transport/handler.py")
    p8(root, "check")  # an explicit file wins over the alternate home: this is now an internal import
    consumer = os.path.join(root, "demo", "orders", "_impl")
    os.makedirs(consumer)
    with open(os.path.join(consumer, "__init__.py"), "w") as f:
        f.write("from demo.transport.handler import build\n")
    assert "reaches behind the interface of store" in p8(root, "check", ok=False)
    os.remove(os.path.join(consumer, "__init__.py"))
    with open(source, "w") as f:
        f.write("from demo.store.interface import Store\n")
    schematic(root, lambda s: (next(m for m in s["modules"] if m["id"] == "contracts")["files"].remove("demo/store/interface.py"),
                               next(m for m in s["modules"] if m["id"] == "orders")["files"].append("demo/store/interface.py")))
    assert "no arrow store -> orders" in p8(root, "check", ok=False)
    schematic(root, lambda s: s["arrows"].append(["store", "orders"]))
    p8(root, "check")


def test_composition_and_design_interfaces_keep_runtime_dependencies(tmp_path, monkeypatch):
    """CHK-24: composition wires declared modules; design-owned interfaces keep runtime dependencies; arrow ends exist.
    With P8-18: a check that judged no file of the project fails and says so, never passes.
    With P8-19: p8 check -C <project> judges the project's own files whatever GIT_DIR the shell carries.
    With P8-26: where no p8b came with the tool, p8 check fails with the one line that says what to do."""
    root = designed(tmp_path, "store,orders")
    schematic(root, lambda s: s.update(arrows=[["app", "store"], ["orders", "store"]]))
    with open(os.path.join(root, "demo", "app.py"), "w") as f:
        f.write("from demo.store._impl import build\n")
    with open(os.path.join(root, "demo", "orders", "interface.py"), "a") as f:
        f.write("\nfrom demo.store.interface import Store\n")
    p8(root, "check")
    schematic(root, lambda s: s.update(arrows=[["orders", "store"]]))
    assert "no arrow app -> store" in p8(root, "check", ok=False)
    schematic(root, lambda s: s.update(arrows=[["app", "store"], ["orders", "store"], ["phantom", "store"]]))
    assert 'an arrow names module "phantom", which is not drawn' in run(root, "check").stderr
    schematic(root, lambda s: s.update(arrows=[["app", "store"], ["orders", "store"]]))
    with open(os.path.join(root, "stray.py"), "w") as f:
        f.write("x = 1\n")
    git(str(tmp_path), "init", "-q", "other")
    monkeypatch.setenv("GIT_DIR", str(tmp_path / "other" / ".git"))  # as git bisect run hands it to the command it runs
    (tmp_path / "other" / ".git" / "info" / "exclude").write_text("*\n")
    blind = run(os.path.join(root, "demo"), "check")  # P8-18: Git answers for the other repository and lists no file here
    given = run(str(tmp_path), "check", "-C", root)  # P8-19
    monkeypatch.delenv("GIT_DIR")
    assert blind.returncode == 1 and "p8 check judged no file of the project" in blind.stdout and "GIT_DIR" in blind.stdout
    assert given.returncode == 1 and "stray.py: in no module" in given.stdout, given.stdout + given.stderr
    os.remove(os.path.join(root, "stray.py"))
    bare = tmp_path / "bare"  # P8-26: a checkout of the tool in which nobody built the core
    shutil.copytree(os.path.dirname(P8), bare / "tools", ignore=shutil.ignore_patterns("__pycache__"))
    blind = subprocess.run([sys.executable, str(bare / "tools" / "p8.py"), "check"], cwd=root, capture_output=True, text=True, env=ENV)
    assert blind.returncode == 1 and blind.stdout == "" and blind.stderr.count("\n") == 1 and "dune build --root core" in blind.stderr
