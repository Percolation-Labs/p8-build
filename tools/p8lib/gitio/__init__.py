"""The repository and the project in it: where the project is, its schematic, and every call to Git.

Uses: nothing in the tool.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    git_out(*a: str) -> str
        One git command run where the tool was started, before the project is known.
    project_root() -> str
        The project is the nearest folder above the current one that holds .p8/schematic.json.
    git(*a: str, inp: str | None=None, check: bool=True, env: dict[str, str] | None=None) -> Done
        One git command run in the project root.
    schematic() -> Json
        The schematic of the project, read from .p8/schematic.json.
    local(path: str) -> str | None
        A path as Git reports it, made relative to the project.
    tip(ref: str=BOARD) -> str | None
        The commit a ref points at, or None if there is no such ref.
    commit_at(ref: str) -> str
        The commit a ref points at.
    is_ancestor(old: str, new: str) -> bool
        Whether one commit is in the history of another.
    blob_at(commit: str | None, path: str) -> str | None
        The blob a path holds at a commit, or None.
    identity(who: str, mail: str | None=None, when: str | None=None) -> dict[str, str]
        The environment in which Git writes a commit as this author and committer, at this time if one is given.
    identity_of(commit: str) -> dict[str, str]
        The identity and the time a commit was written with, so a copy of it reads the same.
    new_tree(base: str | None, files: dict[str, str]) -> str
        The tree of base with these files changed, built in an index of its own.
    new_commit(parent: str | None, files: dict[str, str], message: str, who: str='p8', when: int | None=None) -> str
        Make a commit on top of parent with these files changed.
    tree_of(commit: str) -> str
        The tree of a commit.
"""
from p8 import (  # noqa: F401
    Json,
    Args,
    Done,
    git_out,
    project_root,
    TOP,
    ROOT,
    PREFIX,
    P8DIR,
    ENTRY,
    ZERO,
    BOARD,
    REMOTE,
    git,
    schematic,
    PKG,
    PROJECT,
    FORMER,
    local,
    tip,
    commit_at,
    is_ancestor,
    blob_at,
    identity,
    identity_of,
    new_tree,
    new_commit,
    tree_of)
