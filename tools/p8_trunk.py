"""The trunk's tool, kept as a copy of its own for ./p8 to run.

Agents share one folder, and a put writes into it before anything is verified. A tool that is edited with itself can
not run from there: one broken put would stop every agent. So the launcher p8 runs a copy of the last commit, which
this file makes, once for each commit, in <git dir>/p8/tool:

  <commit>.<random>/   what p8 needs beside it, as the commit holds it, and MADE, which says of what it was made
  at                   the commit the trunk stood at, and the copy that stands for it
  trunk                a link to that copy, for what must name one place for good, as the push hook does
  said                 what ./p8 says before every command, while the trunk's own tool does not start

The launcher reads this file from the commit and hands it to python3, so a put cannot break it either. It must parse
on every python3, as p8.py does, and it uses nothing of the tool.
"""
import io, json, os, shutil, subprocess, sys, tarfile, tempfile, time

NEEDS = (3, 10)  # as p8.py says it
PARTS = ("tools", "skills", "core/ci", "core/packs", ".p8", "VERSION", "p8")  # what the tool reads beside itself
SAME = ("tools", "skills", "core", ".p8/contracts", "VERSION", "p8")  # two commits with these alike share one copy
KEEP_SECS = 24 * 3600.0  # how long a copy stays once another took its place: a command may still run from it
BACK = 20  # how many commits of the tool are tried when the trunk's own does not start

START = "import sys; sys.path.insert(0, sys.argv[1]); from p8lib.cli import parser; parser()"


def git(where: str, *args: str) -> str:
    """What one Git command on this repository says."""
    return subprocess.run(["git", "--git-dir=" + where, *args], check=True, stdout=subprocess.PIPE, universal_newlines=True).stdout


def replaced(path: str, text: str) -> None:
    """Write a file whole or not at all, whoever reads it meanwhile."""
    new = "%s.%d" % (path, os.getpid())
    with open(new, "w") as f:
        f.write(text)
    os.replace(new, path)


def held(where: str, commit: str, parts: "tuple[str, ...]") -> "dict[str, str]":
    """Each of these paths the commit holds, with the name of its content."""
    rows = git(where, "ls-tree", "--full-tree", commit, "--", *parts).splitlines()
    return {row.split("\t", 1)[1]: row.split()[2] for row in rows}


def made(where: str, commit: str) -> str:
    """Make a copy of what one commit holds. It is complete before anything names it, and a whole one
    made before serves again. Answers its folder's name."""
    home = os.path.join(where, "p8", "tool")
    for name in os.listdir(home):
        if name.startswith(commit[:12] + ".") and note(where, name).get("commit") == commit:
            os.utime(os.path.join(home, name))  # it is in use again, so it is not old
            return name
    there = tempfile.mkdtemp(prefix=commit[:12] + ".", dir=home)
    os.chmod(there, 0o755)
    data = subprocess.run(["git", "--git-dir=" + where, "archive", commit, "--"] + sorted(held(where, commit, PARTS)),
                          check=True, stdout=subprocess.PIPE).stdout
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(there, filter="data")
        else:
            tar.extractall(there)
    replaced(os.path.join(there, "MADE"), json.dumps({"commit": commit, "same": held(where, commit, SAME)}))
    return os.path.basename(there)


def fault(where: str, name: str) -> str:
    """Why the tool of a copy does not start on the project as its own commit holds it. Empty when it starts."""
    there = os.path.join(where, "p8", "tool", name)
    env = dict(os.environ, GIT_DIR=os.path.abspath(where), GIT_WORK_TREE=there, P8_NO_RECORD="1", P8_OFFLINE="1")
    r = subprocess.run([sys.executable, "-c", START, os.path.join(there, "tools")], cwd=there, env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    return "" if r.returncode == 0 else (r.stderr.strip().splitlines() or ["it ended with status %d" % r.returncode])[-1]


def note(where: str, name: str) -> "dict[str, object]":
    """What a copy says it was made of. Empty when there is no whole copy of that name."""
    try:
        with open(os.path.join(where, "p8", "tool", name, "MADE")) as f:
            found = json.load(f)
            return found if isinstance(found, dict) else {}
    except (OSError, ValueError):
        return {}


def current(where: str) -> str:
    """The copy that stands for the trunk now, or nothing."""
    try:
        with open(os.path.join(where, "p8", "tool", "at")) as f:
            name = f.read().split()[1]
    except (OSError, IndexError):
        return ""
    return name if note(where, name) else ""


def that_starts(where: str, head: str, last: str) -> "tuple[str, str]":
    """The copy to run for a commit, and why it is not that commit's own: the last copy that started, or else the
    newest commit of the tool before it that does."""
    name = made(where, head)
    why = fault(where, name)
    if not why or last:
        return (last, why) if why else (name, "")
    for commit in git(where, "log", "--format=%H", "-n", str(BACK + 1), head, "--", "tools").split():
        older = made(where, commit) if commit != head and held(where, commit, ("tools/p8.py",)) else ""
        if older and not fault(where, older):
            return older, why
    sys.exit("p8: the tool of %s does not start: %s" % (head[:8], why))


def stands(where: str, head: str, name: str, why: str) -> None:
    """Let one copy stand for the trunk at this commit, and take away those that stood long ago."""
    home, last = os.path.join(where, "p8", "tool"), current(where)
    if last and last != name:
        os.utime(os.path.join(home, last))  # from now on it is old
    link = os.path.join(home, "trunk.%d" % os.getpid())
    os.symlink(name, link)
    os.replace(link, os.path.join(home, "trunk"))
    replaced(os.path.join(home, "said"), why and (
        "p8: the trunk's own tool, at %s, does not start: %s\n    This command runs the tool of %s, the last that did. Fix it on a card "
        "as anything else, and p8 moves on with the commit. P8_TOOL=<commit> runs the tool of another commit.\n" % (
            head[:8], why, str(note(where, name).get("commit"))[:8])))
    replaced(os.path.join(home, "at"), "%s %s\n" % (head, name))
    for other in os.listdir(home):
        path = os.path.join(home, other)
        if os.path.isdir(path) and not os.path.islink(path) and other != name and time.time() - os.path.getmtime(path) > KEEP_SECS:
            shutil.rmtree(path, ignore_errors=True)


def hook_moved(here: str, where: str) -> None:
    """Point a push hook that p8 guard wrote for the tool in the shared folder at the trunk's copy, word for word as
    p8 guard writes it now. The hook of anyone else is left alone."""
    hook = git(where, "rev-parse", "--git-path", "hooks/pre-push").strip()
    old, new = os.path.join(os.path.realpath(os.path.join(here, "tools")), "p8.py"), os.path.join(os.path.realpath(where), "p8", "tool", "trunk", "tools", "p8.py")
    try:
        with open(hook) as f:
            text = f.read()
    except OSError:
        return
    if text.startswith("#!/bin/sh\n# Installed by p8 guard.") and text.endswith('exec python3 "%s" pre-push "$@"\n' % old):
        replaced(hook, text.replace(old, new))
        os.chmod(hook, 0o755)


def main(here: str, where: str, head: str, asked: str = "") -> None:
    """Print the name of the copy to run: the one for the trunk at head, or one of the commit asked for, which stands
    for nothing and is run as it is."""
    if sys.version_info < NEEDS:
        sys.exit(3)
    where = os.path.abspath(where)
    os.makedirs(os.path.join(where, "p8", "tool"), exist_ok=True)
    if asked:
        print(made(where, git(where, "rev-parse", "-q", "--verify", asked + "^{commit}").strip()))
        return
    last = current(where)
    if last and note(where, last).get("same") == held(where, head, SAME):
        name, why = last, ""
    else:
        name, why = that_starts(where, head, last)
    stands(where, head, name, why)
    hook_moved(here, where)
    print(name)


if __name__ == "__main__":
    main(*sys.argv[1:])
