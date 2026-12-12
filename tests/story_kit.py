"""What every story of the tool starts from: a scratch project, the tool run inside it, and Git as the designer."""
import json, os, subprocess, sys
from typing import Callable

P8 = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools", "p8.py")
ENV = {k: v for k, v in os.environ.items() if k != "P8_OFFLINE"}  # the stories need a board that syncs
ADR = "## Context\nc\n## Decision\nd\n## Consequences\n%s\n## Alternatives rejected\nf\n"


def run(cwd: str, *args: str) -> "subprocess.CompletedProcess[str]":
    """The tool, run in a folder, with whatever it answered."""
    return subprocess.run([sys.executable, P8, *args], cwd=cwd, capture_output=True, text=True, env=ENV)


def p8(cwd: str, *args: str, ok: bool = True) -> str:
    """The tool's output, after asserting that it succeeded, or that it failed when ok is False."""
    r = run(cwd, *args)
    assert (r.returncode == 0) == ok, r.stdout + r.stderr
    return r.stdout


def git(cwd: str, *args: str) -> None:
    subprocess.run(["git", "-c", "user.name=design", "-c", "user.email=design@p8.local", *args], cwd=cwd, check=True, capture_output=True)


def head(a: str) -> str:
    return subprocess.run(["git", "rev-parse", "HEAD"], cwd=a, capture_output=True, text=True).stdout


def status(a: str) -> str:
    return subprocess.run(["git", "status", "--porcelain"], cwd=a, capture_output=True, text=True).stdout


def designed(tmp_path: "os.PathLike[str]", modules: str = "store", origin: bool = False) -> str:
    """A new project with its design committed. With origin, a bare origin beside it that already has main."""
    a = os.path.join(str(tmp_path), "a")
    p8(str(tmp_path), "init", a, "--package", "demo", "--modules", modules)
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "design")
    if origin:
        there = os.path.join(str(tmp_path), "origin.git")
        git(str(tmp_path), "init", "-q", "--bare", "-b", "main", there)
        git(a, "remote", "add", "origin", there); git(a, "push", "-q", "origin", "main")
    return a


def project(tmp_path: "os.PathLike[str]") -> str:
    """A committed design with two modules, and Ada on the card store."""
    a = designed(tmp_path, "store,orders")
    p8(a, "claim", "store", "--agent", "Ada")
    os.makedirs(os.path.join(a, "demo", "store", "_impl"))
    return a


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
