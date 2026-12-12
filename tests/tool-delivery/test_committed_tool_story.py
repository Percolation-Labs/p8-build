"""Story of the delivery module: a clean copy is judged by the tool that is committed, never the shared folder's."""
import os, shutil, subprocess, sys

from story_kit import ENV, P8, designed, git, schematic

STRICT = '    sys.exit("stricter: fails every commit")\n'


def test_a_commit_is_judged_by_the_committed_tool(tmp_path):
    """BLD-7: one agent's uncommitted, stricter check fails nobody's commit, and once committed it judges itself."""
    a = designed(tmp_path, "store")
    tools = os.path.join(a, "tools")
    shutil.copytree(os.path.dirname(P8), tools, ignore=shutil.ignore_patterns("__pycache__", ".mypy_cache"))
    schematic(a, lambda s: (next(m for m in s["modules"] if m["id"] == "project")["homes"].append("tools"),
                            s["cards"].append({"id": "tool", "module": "project", "title": "A stricter check", "surface": ["project"]})))
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "the tool lives in the project")

    def own(*args: str) -> "subprocess.CompletedProcess[str]":  # the project's own tool, as an agent in it runs it
        return subprocess.run([sys.executable, "-B", os.path.join(tools, "p8.py"), *args], cwd=a, capture_output=True, text=True, env=ENV)

    own("init-board"); own("claim", "store", "--agent", "Ada"); own("claim", "tool", "--agent", "Bo")
    check = os.path.join(tools, "p8lib", "check", "__init__.py")
    with open(check) as f:
        body = f.read()
    marker = '    s = schematic()\n    bad = '
    assert marker in body
    with open(check, "w") as f:  # Bo's unfinished work, in the folder everyone shares
        f.write(body.replace(marker, STRICT + marker, 1))
    assert "stricter" in own("check").stderr
    impl = os.path.join(a, "demo", "store", "_impl", "__init__.py")
    os.makedirs(os.path.dirname(impl))
    with open(impl, "w") as f:
        f.write("def build() -> object:\n    return object()\n")
    ada = own("commit", "store", "--agent", "Ada", "-m", "store: build")
    assert ada.returncode == 0 and "committed" in ada.stdout, ada.stdout + ada.stderr
    bo = own("commit", "tool", "--agent", "Bo", "-m", "project: a stricter check")
    said = bo.stdout + bo.stderr
    assert bo.returncode != 0 and "stricter" in said and "taken back" in said
    log = subprocess.run(["git", "log", "-1", "--format=%s"], cwd=a, capture_output=True, text=True).stdout
    assert log.strip() == "store: build"
