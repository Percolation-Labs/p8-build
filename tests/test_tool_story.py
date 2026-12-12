"""The story of the whole tool: a new developer starts a project and an agent can work in it."""
import os, subprocess, sys

from story_kit import ENV, P8, designed, git, p8, run, schematic, status


def test_a_new_project_is_ready_for_an_agent(tmp_path):
    """STORY-1, STORY-2: after init, which never overwrites a project, an agent can claim a card, build inside its box, commit and close the card."""
    root = designed(tmp_path, "store,orders")
    again = run(str(tmp_path), "init", root, "--package", "demo", "--modules", "store,orders")
    assert again.returncode != 0 and "is already a project" in again.stderr  # STORY-2: refused by the rule, not by a crash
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
    assert "demo/orders/interface.py" in status(root)


def test_a_project_from_a_name_alone_is_founded_by_its_cards(tmp_path):
    """FND-3: p8 init --modules adds the modules at the fourth card and not before, so the card finds its work and can be closed."""
    root = os.path.join(str(tmp_path), "a")
    p8(str(tmp_path), "init", root)
    early = run(root, "init", ".", "--modules", "store,orders")
    assert early.returncode == 1 and "p8 claim 4-schematic --agent <you>" in early.stderr and status(root) == ""
    p8(root, "claim", "4-schematic", "--agent", "Ada")
    assert "added 2 modules" in p8(root, "init", ".", "--modules", "store,orders")
    schematic(root, lambda s: s.update(status="Signed off by Ada"))
    git(root, "add", "-A"); git(root, "commit", "-q", "-m", "design")
    p8(root, "hand-back", "4-schematic", "--agent", "Ada", "--why", "drawn")
    assert "p8 cut <card>" in p8(root, "claim", "7-first-cards", "--agent", "Ada")
    p8(root, "cut", "shelf", "--module", "store", "--title", "A shelf", "--surface", "store", "--agent", "Ada")
    p8(root, "done", "7-first-cards", "--agent", "Ada")  # FND-8: the cuts are its work, and no other commit is asked for
    assert status(root) == ""
    p8(root, "claim", "shelf", "--agent", "Bram")

def test_the_clauses_of_one_module_are_read_on_their_own(tmp_path):
    """LIST-1: p8 clauses with a module or a prefix prints only its clauses and the count for them, and an unknown name is refused with the names there are."""
    root = designed(tmp_path, "store,orders")
    git(root, "commit", "--allow-empty", "-m", "design\n\nClause: STO-1: a row is read back\nClause: STO-2: rows are sorted\nClause: ORD-1: stock is reserved\nSupersedes: STO-2")
    assert p8(root, "clauses") == "ORD-1   stock is reserved\nSTO-1   a row is read back\n2 live, 1 superseded\n"
    only = "STO-1   a row is read back\n1 live, 1 superseded in STO\n"
    assert p8(root, "clauses", "STO") == p8(root, "clauses", "store") == only
    unknown = run(root, "clauses", "stock")
    assert unknown.returncode == 1 and unknown.stdout == ""
    assert "named stock" in unknown.stderr and "ORD, PRJ, STO" in unknown.stderr and "orders, project, store" in unknown.stderr


def test_the_real_git_is_found_past_the_stand_in(tmp_path):
    """GIT-9: where /usr/bin/git only stands in for the real git, the tool puts the real one just before it on PATH and moves nothing else."""
    root, real = designed(tmp_path), tmp_path / "dev" / "usr" / "bin"
    real.mkdir(parents=True); (real / "git").write_text("")
    ask = ("import sys; sys.path.insert(0, %r); from p8lib.gitio import past_the_stand_in as p; d = sys.argv[1:]; "
           "print(p('/mine:/usr/bin:/bin', d)); print(p('/mine:/usr/bin:/bin', ['/none'])); print(p('/mine:/bin', d))" % os.path.dirname(P8))
    said = subprocess.run([sys.executable, "-c", ask, "/none", str(tmp_path / "dev")], cwd=root, capture_output=True, text=True, env=ENV)
    assert said.stdout.splitlines() == ["/mine:%s:/usr/bin:/bin" % real, "/mine:/usr/bin:/bin", "/mine:/bin"], said.stderr
