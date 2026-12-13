"""Answers kept from one command to the next. The history of HEAD, read with a format that names nothing but the
commits themselves, is the same answer for as long as HEAD stays where it is, so a command that asks it again while the
trunk has not moved reads what the last one was told instead of starting Git."""
from __future__ import annotations

import hashlib, json, os, re, subprocess, tempfile
from typing import Callable

# A format whose placeholders say only what a commit holds: its hash, its time, its message and trailers. A name, a
# date in a person's format or a decoration can change while HEAD stays, so a format with one is never kept.
FIXED_FORMAT = re.compile(r"--format=(?:[^%]|%(?:[hHnsbB%]|[ac]t|x[0-9a-fA-F]{2}|\(trailers[^)]*\)))*")

Done = subprocess.CompletedProcess[str]

PLAIN = ("--reverse", "-1", "--", "HEAD", ".")  # the other words such a question may hold

def keepable(a: tuple[str, ...]) -> bool:
    """Whether a question is a log of HEAD that HEAD alone decides."""
    return a[0] == "log" and "HEAD" in a and all(x in PLAIN or FIXED_FORMAT.fullmatch(x) for x in a[1:])

def kept(folder: str, place: str, head: str, a: tuple[str, ...], ask: Callable[[], Done]) -> Done:
    """The answer to a keepable question at this HEAD, asked from one place in the repository: the one kept for it, or
    what Git says, kept for the next command when Git answered it. One file holds the latest answer of each question
    from each place, so nothing grows."""
    path = os.path.join(folder, "kept-" + hashlib.sha1(json.dumps([place, *a]).encode()).hexdigest()[:16])
    try:
        with open(path) as f:
            held = json.load(f)
        if held["head"] == head:
            return Done(a, 0, str(held["said"]), "")
    except (OSError, ValueError, KeyError, TypeError):
        pass  # never kept, or kept by a command stopped halfway: Git is asked
    r = ask()
    if r.returncode == 0:
        fd, beside = tempfile.mkstemp(prefix="kept-", dir=folder)
        with os.fdopen(fd, "w") as f:
            json.dump({"head": head, "said": r.stdout}, f)
        os.replace(beside, path)
    return r
