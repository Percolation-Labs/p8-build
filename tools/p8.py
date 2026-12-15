#!/usr/bin/env python3
"""p8: a v0 stand-in for the P8 Build core, written in Python so the process can be tried today.

State lives in Git. Clauses are lines in commit messages on the trunk. The board is the branch p8-board:
one file per card and one commit per event, so any clone on any device sees the same board.

This file is the entry point. The tool itself is the modules under p8lib, one folder each. It must parse on every
python3, however old, because it is what tells a person that theirs is too old for the rest.
"""
import json, os, subprocess, sys, traceback

HERE = os.path.dirname(os.path.abspath(__file__))

NEEDS = (3, 10)  # the oldest Python the modules under p8lib import on

def _pre_push() -> None:
    """Called by Git before a push, from the top of the repository. Each line on stdin is: local ref, local sha,
    remote ref, remote sha. The push is refused if any project here delivers through pull requests."""
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip()
    files = subprocess.run(["git", "ls-files", ".p8/config.json", "*/.p8/config.json"], cwd=top, capture_output=True, text=True).stdout.split()
    guarded = [f for f in files if json.load(open(os.path.join(top, f))).get("delivery", {}).get("pull_requests", True)]
    if not guarded:
        sys.exit(0)
    for line in sys.stdin:
        parts = line.split()
        if len(parts) == 4 and parts[2] == "refs/heads/main" and parts[3] != "0" * 40:
            sys.exit("p8: delivery.pull_requests is true, so main on origin moves only through a pull request.\n"
                     "    Use: p8 pr <name> --title \"ADR: ...\" --body <file>\n"
                     "    To push straight to main, a person sets: p8 set delivery.pull_requests false")
    sys.exit(0)

OUTSIDE = """usage: p8 init DIR --package NAME --modules a,b,c
       p8 init DIR             a project from a name alone, with its founding as the first cards
       p8 <command> ...        from inside a project
       p8 --version            the version of this tool, from anywhere

This folder is not inside a P8 Build project, so only init can run here. It makes one in DIR: the schematic,
the settings, the rules, the skills, the contracts and the board. DIR may be an empty folder outside any Git
repository. Run p8 --help again inside the project to see every command."""

def _refuse_old_python() -> None:
    """Stop on a Python the tool cannot be imported on, before any of it is, so no command leaves half its work."""
    if sys.version_info < NEEDS:
        sys.exit("p8: this is Python %s (%s) and p8 needs %s or newer. p8 runs with the first python3 on your PATH, so put a newer "
                 "one first: PATH=\"<the folder that holds it>:$PATH\"" % (
                     ".".join(map(str, sys.version_info[:3])), sys.executable, ".".join(map(str, NEEDS))))

REPOSITORY = ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX", "GIT_COMMON_DIR", "GIT_OBJECT_DIRECTORY")

def _given_project() -> None:
    """p8 <command> -C DIR runs the command in DIR, as git -C does. The folder given decides the repository: the
    variables by which a shell points Git elsewhere, as git bisect run hands its own GIT_DIR to what it runs, are
    cleared for this process and every process it starts, so Git answers for that folder and for nothing else."""
    if len(sys.argv) < 4 or sys.argv[2] != "-C":
        return
    if not os.path.isdir(sys.argv[3]):
        sys.exit("p8: -C %s is not a folder" % sys.argv[3])
    os.chdir(sys.argv[3])
    del sys.argv[2:4]
    for name in REPOSITORY:
        os.environ.pop(name, None)

def _version() -> str:
    """The version of this tool, from the file VERSION that a release and this repository both keep beside it."""
    try:
        with open(os.path.join(os.path.dirname(os.path.dirname(os.path.realpath(__file__))), "VERSION")) as f:
            return f.read().strip()
    except OSError:
        return "of no known version: no file VERSION is beside it"

def _way_out() -> str:
    """What a person can run when the trunk's tool itself is at fault, with the commit of the tool before it."""
    r = subprocess.run(["git", "log", "-1", "--skip=1", "--format=%h", "--", ":(top)tools"], capture_output=True, text=True)
    return ("p8: the trunk's tool failed with the error above, which is a fault in it or in a file it reads. Until that is fixed, "
            "P8_TOOL=<commit> ./p8 <command> runs the tool of another commit, such as %s, the one before the last change of the tool. "
            "P8_TOOL=<folder> ./p8 <command> runs the one in a folder." % (r.stdout.strip() or "git log --oneline -- tools shows"))

def _the_tool() -> None:
    """Run the tool. In a copy of the trunk's tool, as ./p8 runs it, an error nobody foresaw ends with the way out."""
    if not os.path.isfile(os.path.join(os.path.dirname(HERE), "MADE")):
        return _run()
    try:
        _run()
    except Exception:
        traceback.print_exc()
        sys.exit(_way_out())

def _run() -> None:
    """Run the command. Importing it finds the project and stops if there is none: then a bare p8 or a call for
    help is answered with what can be done from here, and any other command is told how to get a project."""
    try:
        from p8lib.cli import main as run
    except SystemExit as stop:
        if len(sys.argv) == 1 or sys.argv[1] in ("-h", "--help", "help"):
            print(OUTSIDE)
            sys.exit(0)
        sys.exit("%s\n    To make a project here: p8 init . --package NAME --modules a,b,c" % stop.code)
    run()

def main() -> None:
    """Run the command the command line names. The push hook and init run before a project is looked for,
    because the hook is called from the top of a repository and init is what makes a project. The hook needs nothing
    of the tool, so it answers a push on any python3, and so is the version told. Everything else needs a Python the tool runs on."""
    sys.path.insert(0, HERE)
    if len(sys.argv) > 1 and sys.argv[1] == "pre-push":
        _pre_push()
    if len(sys.argv) > 1 and sys.argv[1] == "--version":
        print("p8 " + _version())
        sys.exit(0)
    _refuse_old_python()
    if len(sys.argv) > 2 and sys.argv[1] == "init":  # p8 init alone, inside a project, brings its board in step with the schematic
        import p8_init
        p8_init.main(sys.argv[2:])
        sys.exit(0)
    _given_project()
    _the_tool()

if __name__ == "__main__":
    main()
