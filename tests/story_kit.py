"""What every story of the tool starts from: a scratch project, the tool run inside it, and Git as the designer."""
import atexit, contextlib, inspect, io, json, os, runpy, shutil, subprocess, sys, tempfile, time
from typing import Callable, Iterator

P8 = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools", "p8.py")
# The stories bring their own Git identity, over whatever the machine has or lacks: a runner has none, and p8 init commits as the person.
os.environ.update(GIT_CONFIG_COUNT="2", GIT_CONFIG_KEY_0="user.name", GIT_CONFIG_VALUE_0="design", GIT_CONFIG_KEY_1="user.email",
                  GIT_CONFIG_VALUE_1="design@p8.local")
ENV = {k: v for k, v in os.environ.items() if k not in ("P8_OFFLINE", "P8_TOOL")}  # the stories need a board that syncs, and the tool they name themselves
PREPARED: dict[tuple[str, bool], str] = {}  # the prepared project of each kind, by its modules and whether it has an origin
KEPT = {"p8lib", "p8lib.types", "p8lib.types.codec", "p8lib.types.card", "p8lib.types.event", "p8lib.types.flash"}  # kept between runs, see stale
ADR = "## Context\nc\n## Decision\nd\n## Consequences\n%s\n## Alternatives rejected\nf\n"


def run(cwd: str, *args: str) -> "subprocess.CompletedProcess[str]":
    """The tool, run in a folder, with whatever it answered. The entry script is run inside the test's own process,
    from a fresh import of the tool each time, because starting Python was most of what a story cost. Whatever the
    tool starts itself, the clean copy of a commit and the push hook, is still a process of its own."""
    was, out, err, code = (os.getcwd(), sys.argv, sys.path[:], dict(os.environ), sys.dont_write_bytecode), io.StringIO(), io.StringIO(), 0
    forget()
    os.chdir(cwd); sys.argv = [P8, *args]; os.environ.pop("P8_OFFLINE", None)
    sys.dont_write_bytecode = False  # as when the tool is its own process: compiled once, then read back on every import
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            runpy.run_path(P8, run_name="__main__")
    except SystemExit as stop:
        code = stop.code if isinstance(stop.code, int) else 0 if stop.code is None else 1
        err.write("" if isinstance(stop.code, int) or stop.code is None else "%s\n" % stop.code)
    finally:
        os.chdir(was[0]); sys.argv, sys.path[:], sys.dont_write_bytecode = was[1], was[2], was[4]
        os.environ.clear(); os.environ.update(was[3])
    return subprocess.CompletedProcess([P8, *args], code, out.getvalue(), err.getvalue())


def stale(name: str) -> bool:
    """Whether a module of the tool must be imported again for the next run: every module that finds the project as
    it is imported, or imports one that does. The generated types under p8lib.types import nothing of the tool and
    hold no state, so a run is the same with them kept, and creating their dataclasses again was a third of a run."""
    if name.split(".")[0] not in ("p8lib", "p8_init"):
        return False
    return name not in KEPT or any(stale(m) for m in tool_imports(sys.modules[name]))


def tool_imports(module: object) -> set[str]:
    """The modules of the tool a module took names from: what its globals were defined in. A package's own
    submodules are its children, not what it imports."""
    me = getattr(module, "__name__", "")
    found = {getattr(v, "__name__", "") if inspect.ismodule(v) else getattr(v, "__module__", "") for v in vars(module).values()}
    return {m for m in found if isinstance(m, str) and m.split(".")[0] in ("p8lib", "p8_init") and m in sys.modules
            and m != me and not m.startswith(me + ".")}


def forget() -> None:
    """Take out of the interpreter every module of the tool a run must import again, and its name from its package,
    so the next run imports it as a process of its own would."""
    for name in [m for m in sys.modules if stale(m)]:
        del sys.modules[name]
        parent, _, child = name.rpartition(".")
        if parent in sys.modules and getattr(sys.modules[parent], child, None) is not None:
            delattr(sys.modules[parent], child)


def p8(cwd: str, *args: str, ok: bool = True) -> str:
    """The tool's output, after asserting that it succeeded, or that it failed when ok is False."""
    r = run(cwd, *args)
    assert (r.returncode == 0) == ok, r.stdout + r.stderr
    return r.stdout


@contextlib.contextmanager
def clock(minutes: float) -> Iterator[None]:
    """Every command run inside reads and writes the time that many minutes from now, or before now when negative."""
    with tempfile.NamedTemporaryFile("w", prefix="p8-clock-") as f:
        f.write("%.3f" % (time.time() + 60 * minutes)); f.flush()
        was = os.environ.get("P8_CLOCK")
        os.environ["P8_CLOCK"] = f.name
        try:
            yield
        finally:
            os.environ.pop("P8_CLOCK") if was is None else os.environ.update(P8_CLOCK=was)


def git(cwd: str, *args: str) -> None:
    subprocess.run(["git", "-c", "user.name=design", "-c", "user.email=design@p8.local", *args], cwd=cwd, check=True, capture_output=True)


def head(a: str) -> str:
    return subprocess.run(["git", "rev-parse", "HEAD"], cwd=a, capture_output=True, text=True).stdout


def status(a: str) -> str:
    return subprocess.run(["git", "status", "--porcelain"], cwd=a, capture_output=True, text=True).stdout


def prepared(modules: str, origin: bool) -> str:
    """A folder holding a new project with its design committed, and with origin a bare origin beside it that already
    has main. It is made once for each kind and every story starts from a copy, so no story pays for init again."""
    key = (modules, origin)
    if key not in PREPARED:
        PREPARED[key] = there = tempfile.mkdtemp(prefix="p8-story-")
        atexit.register(shutil.rmtree, there, True)
        a = os.path.join(there, "a")
        p8(there, "init", a, "--package", "demo", "--modules", modules)
        git(a, "add", "-A"); git(a, "commit", "-q", "-m", "design")
        if origin:
            git(there, "init", "-q", "--bare", "-b", "main", os.path.join(there, "origin.git"))
            git(os.path.join(there, "origin.git"), "config", "receive.autogc", "false")  # origin's own housekeeping is no start of p8's
            git(a, "remote", "add", "origin", os.path.join(there, "origin.git")); git(a, "push", "-q", "origin", "main")
    return PREPARED[key]


def designed(tmp_path: "os.PathLike[str]", modules: str = "store", origin: bool = False) -> str:
    """A new project with its design committed. With origin, a bare origin beside it that already has main."""
    shutil.copytree(prepared(modules, origin), str(tmp_path), dirs_exist_ok=True)
    a = os.path.join(str(tmp_path), "a")
    if origin:
        git(a, "remote", "set-url", "origin", os.path.join(str(tmp_path), "origin.git"))
    return a


def project(tmp_path: "os.PathLike[str]") -> str:
    """A committed design with two modules, and Ada on the card store."""
    a = designed(tmp_path, "store,orders")
    p8(a, "claim", "store", "--agent", "Ada")
    os.makedirs(os.path.join(a, "demo", "store", "_impl"))
    return a


def put(a: str, card: str, agent: str, files: dict[str, str]) -> str:
    """Write files the way an agent does: open them, write each copy in the scratch space, and put them all in one
    step. Each file then holds exactly the text given. What p8 put said comes back."""
    opened = p8(a, "open", card, *files, "--agent", agent).splitlines()
    for line, text in zip(opened, files.values()):  # p8 open names the copy of each path, in the order they were given
        with open(line[line.index(os.sep):], "w") as f:
            f.write(text)
    return p8(a, "put", card, "--agent", agent)


def more(a: str, path: str, text: str) -> dict[str, str]:
    """One file of the project with a text added at its end, as put takes it."""
    with open(os.path.join(a, path)) as f:
        return {path: f.read() + text}


def schematic(a: str, change: Callable[[dict], object]) -> None:
    """Rewrite the project's schematic through one change."""
    path = os.path.join(a, ".p8", "schematic.json")
    with open(path) as f:
        s = json.load(f)
    change(s)
    with open(path, "w") as f:
        json.dump(s, f, indent=2)


def adr(tmp_path: "os.PathLike[str]", consequences: str = "e") -> str:
    """The path of a decision record with every section, written beside the project."""
    path = os.path.join(str(tmp_path), "adr.md")
    with open(path, "w") as f:
        f.write(ADR % consequences)
    return path
