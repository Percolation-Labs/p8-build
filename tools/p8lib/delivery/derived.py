"""Derived files at a landing: a file the schematic declares derived is rebuilt from its sources, never merged."""
from __future__ import annotations

import os, subprocess, sys, tempfile

from p8lib.gitio import PREFIX, TOP, git, new_tree
from p8lib.jurisdiction import derived_of

def derived(paths: list[str]) -> list[str]:
    """The paths, from the top of the repository, that the schematic declares derived."""
    return [p for p in paths if p.startswith(PREFIX) and derived_of(p[len(PREFIX):])]

def rebuilt(tree: str, paths: list[str]) -> str:
    """The tree with each derived file rebuilt by its command, run at the project's root in a copy of the tree. A
    command that fails stops the landing and says what it said."""
    with tempfile.TemporaryDirectory(prefix="p8-derived-") as copy:
        archive = subprocess.run(["git", "archive", "--format=tar", tree], cwd=TOP, capture_output=True, check=True).stdout
        subprocess.run(["tar", "-x", "-C", copy], input=archive, check=True)
        root = os.path.join(copy, PREFIX)
        blobs: dict[str, str] = {}
        for p in paths:
            command = derived_of(p[len(PREFIX):]) or ""
            r = subprocess.run(command, shell=True, cwd=root, capture_output=True, text=True)
            if r.returncode:
                sys.exit("p8: nothing was moved. The derived file %s could not be rebuilt: %s said %s" % (p, command, (r.stderr or r.stdout).strip()))
            blobs[p] = git("hash-object", "-w", os.path.join(copy, p)).stdout.strip()
        return new_tree(tree, blobs)
