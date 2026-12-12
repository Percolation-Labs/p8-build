#!/usr/bin/env python3
"""p8: a v0 stand-in for the P8 Build core, written in Python so the process can be tried today.

State lives in Git. Clauses are lines in commit messages on the trunk. The board is the branch p8-board:
one file per card and one commit per event, so any clone on any device sees the same board.

This file is the entry point. The tool itself is the modules under p8lib, one folder each.
"""
from __future__ import annotations

import json, os, subprocess, sys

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

def main() -> None:
    """Run the command the command line names. The push hook and init run before a project is looked for,
    because the hook is called from the top of a repository and init is what makes a project."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    if len(sys.argv) > 1 and sys.argv[1] == "pre-push":
        _pre_push()
    if len(sys.argv) > 1 and sys.argv[1] == "init":
        import p8_init
        p8_init.main(sys.argv[2:])
        sys.exit(0)
    from p8lib.cli import main as run  # importing the tool finds the project, and stops if there is none
    run()

if __name__ == "__main__":
    main()
