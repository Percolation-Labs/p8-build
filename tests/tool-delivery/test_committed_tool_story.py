# covers: tool-delivery
"""Story of the delivery module: a clean copy is judged by the tool that is committed, never the shared folder's."""
import os, shutil, subprocess, sys

from story_kit import ENV, P8, designed, git, p8, put, schematic

STRICT = '    sys.exit("stricter: fails every commit")\n'


def dropped_in_a_subfolder(tmp_path) -> None:
    """TXN-25: a drop in a project that is one folder of a larger repository gives back the trunk's version of a file."""
    top, sub = os.path.join(str(tmp_path), "top"), os.path.join(str(tmp_path), "top", "sub")
    os.makedirs(sub)
    git(top, "init", "-q")
    p8(sub, "init", ".", "--package", "demo", "--modules", "store")
    path, trunk = os.path.join(sub, "demo", "store", "_impl", "__init__.py"), "def build() -> object:\n    return object()\n"
    os.makedirs(os.path.dirname(path))
    with open(path, "w") as f:
        f.write(trunk)
    git(top, "add", "-A"); git(top, "commit", "-q", "-m", "design")
    p8(sub, "claim", "store", "--agent", "Ada")
    put(sub, "store", "Ada", {"demo/store/_impl/__init__.py": trunk + "X = 1\n"})
    p8(sub, "open", "store", "demo/store/_impl/__init__.py", "--agent", "Ada", "--close")
    with open(path) as f:
        assert f.read() == trunk


def test_a_commit_is_judged_by_the_committed_tool(tmp_path, monkeypatch):
    """BLD-7: one agent's uncommitted, stricter check fails nobody's commit, and once committed it judges itself."""
    dropped_in_a_subfolder(tmp_path)
    a = designed(tmp_path, "store")
    tools = os.path.join(a, "tools")
    shutil.copytree(os.path.dirname(P8), tools, ignore=shutil.ignore_patterns(".mypy_cache"))  # its bytecode too, which the project ignores
    shutil.copy2(os.path.join(os.path.dirname(os.path.dirname(P8)), "p8"), os.path.join(a, "p8"))
    core = os.path.join(os.path.dirname(os.path.dirname(P8)), "core")
    monkeypatch.setitem(ENV, "P8_PACKS", os.path.join(core, "packs"))
    with open(os.path.join(tools, "p8lib", "gitio", "home.py"), "r+") as f:  # the project holds no core, so its tool is told where one is
        text = f.read().replace("BUILDS = (", "BUILDS = (%r, " % os.path.join(core, "_build", "install", "default", "bin", "p8b"))
        f.seek(0); f.write(text)
    schematic(a, lambda s: ([m["homes"].append("tools") or m.setdefault("files", []).append("p8") for m in s["modules"] if m["id"] == "project"],
                            s["cards"].append({"id": "tool", "module": "project", "title": "A stricter check", "surface": ["project"]})))
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "the tool lives in the project")

    def own(*args: str) -> "subprocess.CompletedProcess[str]":  # the project's own tool, as an agent in it runs it
        return subprocess.run([sys.executable, os.path.join(tools, "p8.py"), *args], cwd=a, capture_output=True, text=True, env=ENV)

    def launched(*args: str) -> "subprocess.CompletedProcess[str]":  # the same through ./p8, which runs the trunk's copy of it
        return subprocess.run([os.path.join(a, "p8"), *args], cwd=a, capture_output=True, text=True, env=ENV)

    own("init"); own("claim", "store", "--agent", "Ada"); own("claim", "tool", "--agent", "Bo")
    check = os.path.join(tools, "p8lib", "check", "__init__.py")
    with open(check) as f:
        body = f.read()
    marker = '    r = asked([])\n'
    assert marker in body
    put(a, "tool", "Bo", {"tools/p8lib/check/__init__.py": body.replace(marker, STRICT + marker, 1)})  # put and not committed, in the folder everyone shares
    assert "stricter" in own("check").stderr
    put(a, "store", "Ada", {"demo/store/_impl/__init__.py": "def build() -> object:\n    return object()\n"})
    ada = launched("commit", "store", "--agent", "Ada", "-m", "store: build")
    assert ada.returncode == 0 and "committed" in ada.stdout, ada.stdout + ada.stderr
    bo = launched("commit", "tool", "--agent", "Bo", "-m", "project: a stricter check")
    said = bo.stdout + bo.stderr
    assert bo.returncode != 0 and "stricter" in said and "taken back" in said
    log = subprocess.run(["git", "log", "-1", "--format=%s"], cwd=a, capture_output=True, text=True).stdout
    assert log.strip() == "store: build"
