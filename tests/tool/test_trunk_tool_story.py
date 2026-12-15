# covers: tool-delivery, tool, tool-gitio, tool-claim
"""Story of a tool edited with itself: ./p8 runs the trunk's copy of it, so what one agent puts stops nobody else."""
import os, shutil, subprocess, sys

from story_kit import ENV, P8, designed, git, p8, put, schematic

HOME = os.path.dirname(os.path.dirname(P8))
BROKEN = "def half_a_put(\n"
GITIO = "tools/p8lib/gitio/__init__.py"
BARE = os.pathsep.join(d for d in os.environ["PATH"].split(os.pathsep) if not any(os.path.exists(os.path.join(d, p)) for p in ("p8", "p8b")))  # no p8 of this machine
Ran = subprocess.CompletedProcess


def launched(a: str, *args: str, **env: str) -> "Ran[str]":
    """./p8 as an agent runs it, with everything it says."""
    return subprocess.run([os.path.join(a, "p8"), *args], cwd=a, capture_output=True, text=True, env=dict(ENV, **env))


def self_hosted(tmp_path) -> str:
    """A project that holds the tool itself, with Bo on the card that changes it."""
    a = designed(tmp_path, "store")
    shutil.copytree(os.path.dirname(P8), os.path.join(a, "tools"), ignore=shutil.ignore_patterns(".mypy_cache", "__pycache__"))
    shutil.copy2(os.path.join(HOME, "p8"), os.path.join(a, "p8"))
    schematic(a, lambda s: (s["modules"].append({"id": "tool", "name": "Tool", "layer": "group", "tier": None, "prefix": "TL", "homes": ["tools", ".p8"], "files": ["p8", "core/main.ml"]}),
                            [m["homes"].remove(".p8") for m in s["modules"] if m["id"] != "tool" and ".p8" in m.get("homes", [])],
                            s["cards"].append({"id": "tool", "module": "tool", "title": "The tool", "surface": ["tool"]})))
    os.mkdir(os.path.join(a, "core"))
    with open(os.path.join(a, "core", "main.ml"), "w") as f:
        f.write("let () = ()\n")
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "the tool lives in the project")
    p8(a, "init"); p8(a, "claim", "tool", "--agent", "Bo"); p8(a, "claim", "store", "--agent", "Ada")
    return a


def refused(a: str, path: str, text: str) -> str:
    """What a put of one file says when it is refused. The shared file is as it was, and the copy is given up."""
    with open(os.path.join(a, path)) as f:
        was = f.read()
    with open(p8(a, "open", "tool", path, "--agent", "Bo").splitlines()[0].split("  ")[-1].strip(), "w") as f:
        f.write(text)
    said = p8(a, "put", "tool", "--agent", "Bo", ok=False)
    with open(os.path.join(a, path)) as f:
        assert f.read() == was
    p8(a, "open", "tool", path, "--agent", "Bo", "--close")
    return said


def finds_its_core(a: str) -> None:
    """TOOL-17: the copy asks the p8b kept for the trunk's core, and one built for another machine is passed over."""
    shared = os.path.join(a, "core", "bin", "p8b")
    tree = subprocess.run(["git", "rev-parse", "HEAD:core"], cwd=a, capture_output=True, text=True).stdout.strip()
    kept = os.path.join(a, ".git", "p8", "core", tree, "p8b")
    os.makedirs(os.path.dirname(shared)); os.makedirs(os.path.dirname(kept))
    with open(shared, "wb") as f:
        f.write(b"\x7fELF for another machine")
    os.chmod(shared, 0o755)
    none = {"PATH": BARE, "HOME": os.path.dirname(a)}  # no release of p8 installed here, which would answer who itself
    alone = launched(a, "who", GITIO, **none)
    assert alone.returncode == 1 and alone.stdout == "" and "dune build --root core" in alone.stderr
    mine = [b for b in (os.path.join(HOME, "core", "bin", "p8b"), os.path.join(HOME, "core", "_build", "install", "default", "bin", "p8b")) if os.path.isfile(b)]
    shutil.copy2(mine[0], kept)
    asked = launched(a, "who", GITIO, **none)
    assert "nobody has it open" in asked.stdout, asked.stdout + asked.stderr


def test_a_broken_put_of_the_tool_stops_nobody_else(tmp_path):
    """TOOL-13: ./p8 runs the trunk's tool from a copy of its own, and p8 try the card's. TOOL-14: in a fresh clone too.
    TOOL-15: a tool that does not start is passed over, and the way out is named. TOOL-16: a put p8 could not read is refused.
    TOOL-19: no symbolic link takes part, and a clone that has the older link loses it and goes on."""
    a = self_hosted(tmp_path)
    hook = os.path.join(a, ".git", "hooks", "pre-push")
    with open(hook) as f:
        guard = f.read()
    with open(hook, "w") as f:
        f.write(guard.replace(P8, os.path.join(os.path.realpath(a), "tools", "p8.py")))
    assert "not JSON" in refused(a, ".p8/schematic.json", "{") and "modules" in refused(a, ".p8/schematic.json", '{"package": "demo", "name": "demo"}')
    assert "does not start p8 here" in refused(a, "p8", "#!/bin/sh\nexec python3 nowhere.py\n")

    finds_its_core(a)

    with open(os.path.join(a, GITIO)) as f:
        whole = f.read()
    put(a, "tool", "Bo", {GITIO: BROKEN + whole})  # what a command that starts in the middle of a put meets, for good
    assert "SyntaxError" in subprocess.run([sys.executable, os.path.join(a, "tools", "p8.py"), "status", "--cards"], cwd=a, capture_output=True, text=True).stderr
    ada = launched(a, "progress", "store", "--agent", "Ada", "--step", "1", "--of", "2")
    assert ada.returncode == 0, ada.stderr
    assert "Ada" in launched(a, "status", "--cards").stdout
    for own in ("./p8", "p8"):
        tried = launched(a, "try", "tool", "--agent", "Bo", "--", own, "status", "--cards")
        assert tried.returncode != 0 and "SyntaxError" in tried.stderr, own
    with open(hook) as f:
        moved = f.read()
    assert "/.git/p8/tool/p8.py" in moved and launched(a, "init").returncode == 0
    with open(hook) as f:
        assert f.read() == moved  # byte for byte what p8 init writes, or the pushes of the board would run it

    git(a, "commit", "-q", "-m", "past every check", "--", GITIO)
    b = os.path.join(str(tmp_path), "b")
    git(a, "clone", "-q", a, b)
    tree = subprocess.run(["git", "rev-parse", "HEAD:core"], cwd=a, capture_output=True, text=True).stdout.strip()
    os.makedirs(os.path.join(b, ".git", "p8", "core", tree))  # the record is read by the core, so this machine has the trunk's
    shutil.copy2(os.path.join(a, ".git", "p8", "core", tree, "p8b"), os.path.join(b, ".git", "p8", "core", tree, "p8b"))
    started = [subprocess.Popen([os.path.join(b, "p8"), "status", "--parked"], cwd=b, env=ENV, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for _ in range(4)]
    assert [s.wait() for s in started] == [0] * 4  # all at once, while there is no copy yet
    for clone in (a, b):  # the one ran a copy that started, the other never ran any
        r = launched(clone, "status", "--parked")
        assert r.returncode == 0 and "does not start" in r.stderr and "P8_TOOL=<commit>" in r.stderr, r.stderr
    older = launched(b, "status", "--parked", P8_TOOL="HEAD~1")
    assert older.returncode == 0 and not older.stderr, older.stderr
    git(b, "revert", "--no-edit", "HEAD")
    home = os.path.join(b, ".git", "p8", "tool")
    trunk, onward, hook = os.path.join(home, "trunk"), os.path.join(home, "p8.py"), os.path.join(b, ".git", "hooks", "pre-push")
    with open(os.path.join(home, "at")) as f:
        name = f.read().split()[1]
    os.symlink(name, trunk)  # as the first p8 with copies left it, and its hook
    os.utime(trunk, (1, 1), follow_symlinks=False)
    with open(hook, "w") as f:
        f.write(moved.replace(os.path.realpath(a), os.path.realpath(b)).replace("tool/p8.py", "tool/trunk/tools/p8.py"))
    assert launched(b, "status", "--parked").stderr == ""
    with open(hook) as f:
        assert '"%s"' % os.path.realpath(onward) in f.read()
    assert not [n for n in os.listdir(home) if os.path.islink(os.path.join(home, n))]  # TOOL-19
    with open(os.path.join(home, "at")) as f:
        line = f.read()
    for at in (line, line[:30], ""):  # whole, and as a container can read a file the Mac replaces
        with open(os.path.join(home, "at"), "w") as f:
            f.write(at)
        through = subprocess.run([sys.executable, onward, "status", "--parked"], cwd=b, capture_output=True, text=True, env=ENV)
        assert through.returncode == 0, through.stderr  # where a hook and p8b call the tool
        assert launched(b, "status", "--parked").returncode == 0

    os.unlink(os.path.join(b, ".p8", "config.json")); os.mkdir(os.path.join(b, ".p8", "config.json"))  # an error nobody foresaw
    lost = launched(b, "set", "flow.agents", "3")
    assert lost.returncode != 0 and "Traceback" in lost.stderr and "P8_TOOL=<commit> ./p8" in lost.stderr
