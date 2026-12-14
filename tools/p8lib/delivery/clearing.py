"""Clearing a scratch space: what the trunk holds goes, and every other file is moved aside and named. [TXN-22]"""
from __future__ import annotations

import filecmp, os, shlex
from contextlib import suppress
from itertools import count

from p8lib.gitio import git
from p8lib.delivery.landing import hashes

def files_in(home: str) -> list[str]:
    """Every file under a scratch space, by its path in the project, whether p8 open put it there or a hand did."""
    found = [os.path.join(d, n) for d, folders, files in os.walk(home)
             for n in files + [f for f in folders if os.path.islink(os.path.join(d, f))]]
    return sorted(os.path.relpath(p, home) for p in found)

def never_opened(home: str, opened: list[str]) -> list[str]:
    """The files of a scratch space that are not open, so no put carries them. One that Git ignores is not named:
    it is what a run left behind, and no commit would take it."""
    loose = sorted(set(files_in(home)) - set(opened))
    ignored = set(git("check-ignore", "-z", "--stdin", inp="\0".join(loose), check=False).stdout.split("\0")) if loose else set()
    return [p for p in loose if p not in ignored]

def say_never_opened(card: str, agent: str, home: str, opened: list[str]) -> None:
    """After a put, name each file it passed over because it was never opened, with the line that opens them all."""
    loose = never_opened(home, opened)
    if loose:
        print("not put: %d files in your scratch space were never opened, so no put and no commit takes them:" % len(loose))
        print("\n".join("  " + p for p in loose))
        print("Open them where they stand, what you wrote is kept, and put again: p8 open %s %s --agent %s" % (card, shlex.join(loose), agent))

def trunk_holds(home: str, paths: list[str], bases: dict[str, str | None]) -> set[str]:
    """Which of these copies may go, because the trunk holds them: what its last commit has at the same path, or a
    copy nobody changed since it was opened, which an earlier commit has there. A link is never one of them."""
    plain = [p for p in paths if "\n" not in p and not os.path.islink(os.path.join(home, p))]
    tree = git("ls-tree", "-r", "-z", "HEAD", check=False).stdout.split("\0") if plain else []
    trunk = {path: meta.split()[2] for meta, _, path in (line.partition("\t") for line in tree if line)}
    now = hashes(plain, home)
    return {p for p in plain if now[p] and (now[p] == trunk.get(p) or now[p] == bases.get(p) and once_held(p, now[p]))}

def once_held(path: str, blob: str | None) -> bool:
    """Whether some commit of the trunk has this content at this path."""
    return bool(git("log", "-1", "--format=%h", "--find-object=%s" % blob, "HEAD", "--", path, check=False).stdout.strip())

def set_aside(home: str, path: str) -> str | None:
    """Move a file out of a card's scratch space into <card>.dropped beside it, where it is kept and holds no lease.
    What was set aside there before stays: another version of the same file goes to <card>.dropped.2, and so on. The
    place it went, or None when there was no file."""
    full = os.path.join(home, path)
    if not os.path.lexists(full):
        return None
    for n in count(1):
        aside = os.path.join(home + (".dropped" if n == 1 else ".dropped.%d" % n), path)
        try:
            os.makedirs(os.path.dirname(aside), exist_ok=True)
        except (FileExistsError, NotADirectoryError):
            continue  # a file was set aside where this one needs a folder
        if not os.path.lexists(aside) or same(full, aside):
            os.replace(full, aside)
            return aside
    return None

def same(one: str, other: str) -> bool:
    """Whether two paths are plain files with the same content, so one of them is enough."""
    return not os.path.islink(one) and not os.path.islink(other) and os.path.isfile(other) and filecmp.cmp(one, other, shallow=False)

def clear(home: str, paths: list[str], bases: dict[str, str | None]) -> None:
    """Take these files out of a scratch space. What the trunk holds is deleted. Everything else is work that is
    nowhere else, so it is moved aside, and each file is named with the place it went."""
    held = trunk_holds(home, paths, bases)
    kept: dict[str, str | None] = {}
    for p in paths:
        if p in held:
            os.unlink(os.path.join(home, p))
        else:
            kept[p] = set_aside(home, p)
    moved = {p: aside for p, aside in kept.items() if aside}
    if moved:
        print("kept: %d files in the scratch space of %s hold what the trunk does not, so they were moved and not deleted:"
              % (len(moved), os.path.basename(home)))
        print("\n".join("  %s, now at %s" % m for m in moved.items()))

def clear_all(home: str, bases: dict[str, str | None]) -> None:
    """Take every file out of a scratch space as clear does, then its folders, which go only while they are empty: a
    file written there meanwhile stays, and the next clearing finds it."""
    clear(home, files_in(home), bases)
    for folder, _, _ in os.walk(home, topdown=False):
        with suppress(OSError):  # not empty
            os.rmdir(folder)
