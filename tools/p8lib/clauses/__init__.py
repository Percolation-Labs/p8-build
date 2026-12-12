"""Clauses: read from the commit messages of the trunk, oldest first.

Uses: gitio.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    clauses() -> tuple[dict[str, Clause], dict[str, Clause]]
        The clauses in the commit messages of the trunk: the live ones and the superseded ones, by id.
    cmd_clauses(a: Args) -> None
        Every live clause with its text, and how many were superseded.
"""
from p8 import (  # noqa: F401
    Clause,
    clauses,
    cmd_clauses)
