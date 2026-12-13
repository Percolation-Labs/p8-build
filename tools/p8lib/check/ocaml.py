"""The length and the branches of OCaml functions, measured from the text alone, with no compiler. Pure.

A function is a top-level let or let rec binding of an .ml file, with every and that follows it: a line that starts
at column 0 with let or and opens one, and it runs to the last non-blank line before the next line that starts at
column 0 with a top-level keyword. A nested let ... in is part of the body it sits in. Comments, strings, quoted
strings and character literals are blanked first, so nothing inside them is counted.

A branch is an arm of a match, a function or a try (the first arm counted at its with or function, each later arm
at its bar, an or-pattern not again) and each if. A bar in a type, such as a polymorphic variant in an annotation,
opens no arm. What this cannot see: a let indented inside a module or a class (its lines count towards the item
that holds it, which is not judged), a let that binds a pattern rather than a name, and && or || as branches.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from typing import NamedTuple


class Function(NamedTuple):
    line: int       # where the binding starts, from 1
    name: str
    lines: int      # from the let to its last non-blank line
    branches: int


@dataclass
class Level:
    """One bracket the token stream is inside, and whether a match, function or try has opened arms in it."""
    bracket: str
    arms: bool = False
    pattern: bool = False   # between the start of an arm and its ->


CHAR = re.compile(r"'(?:\\(?:[\\'\"ntbr ]|[0-9]{3}|x[0-9a-fA-F]{2}|o[0-7]{3})|[^\\'\n])'")
QUOTED = re.compile(r"\{([a-z_]*)\|")
TOP = re.compile(r"(let|and|type|module|open|include|exception|external|class|val)\b|\[@@@|;;")
NAME = re.compile(r"(?:let|and)(?:\s+rec)?\s+(\([^)]*\)|[a-z_][A-Za-z0-9_']*)")
TOKEN = re.compile(r"\[\||\|\]|[A-Za-z_][A-Za-z0-9_']*|[!$%&*+\-./:<=>?@^|~#]+|\S")
OPEN = ("(", "[", "{", "[|", "begin", "struct", "sig", "object")
CLOSE = (")", "]", "}", "|]", "end")


def string_end(src: str, i: int) -> int:
    """Where the string literal that opens at i ends, past its closing quote."""
    j = i + 1
    while j < len(src) and src[j] != '"':
        j += 2 if src[j] == "\\" else 1
    return j + 1


def comment_end(src: str, i: int) -> int:
    """Where the comment that opens at i ends. Comments nest, and a string inside one is read as a string."""
    depth, j = 0, i
    while j < len(src):
        if src.startswith("(*", j):
            depth, j = depth + 1, j + 2
        elif src.startswith("*)", j):
            depth, j = depth - 1, j + 2
            if depth == 0:
                return j
        else:
            j = string_end(src, j) if src[j] == '"' else j + 1
    return j


def literal_end(src: str, i: int) -> int | None:
    """Where the comment or literal that opens at i ends, or None when none opens there."""
    if src.startswith("(*", i):
        return comment_end(src, i)
    if src[i] == '"':
        return string_end(src, i)
    quoted = QUOTED.match(src, i)
    if quoted:
        close = src.find("|%s}" % quoted.group(1), quoted.end())
        return len(src) if close < 0 else close + len(quoted.group(1)) + 2
    after_name = i > 0 and (src[i - 1].isalnum() or src[i - 1] in "_'")
    char = None if src[i] != "'" or after_name else CHAR.match(src, i)
    return char.end() if char else None


def blanked(src: str) -> str:
    """The source with every comment and literal turned to spaces, its line breaks kept so lines still count."""
    out: list[str] = []
    i = 0
    while i < len(src):
        end = literal_end(src, i)
        if end is None:
            out.append(src[i])
            i += 1
        else:
            out.append(re.sub(r"[^\n]", " ", src[i:end]))
            i = end
    return "".join(out)


def bindings(lines: list[str]) -> list[tuple[int, int, str]]:
    """The first line, the line past the last and the name of every top-level let binding, counted from 0."""
    starts = [n for n, l in enumerate(lines) if TOP.match(l)]
    found: list[tuple[int, int, str]] = []
    chain = ""
    for k, n in enumerate(starts):
        word = TOP.match(lines[n]).group(1) or ""
        chain = chain if word == "and" else word
        end = starts[k + 1] if k + 1 < len(starts) else len(lines)
        while end > n + 1 and not lines[end - 1].strip():
            end -= 1
        name = NAME.match(lines[n])
        if chain == "let" and name:
            found.append((n, end, " ".join(name.group(1).split())))
    return found


def step(tok: str, stack: list[Level]) -> int:
    """What one token adds to the branches, keeping the brackets and the arms it opens or closes."""
    top = stack[-1]
    if tok in OPEN:
        stack.append(Level(tok))
    elif tok in CLOSE and len(stack) > 1:
        stack.pop()
    elif tok in ("with", "function") and top.bracket != "{":   # { r with ... } is a record, not a match
        top.arms, top.pattern = True, True
        return 1
    elif tok == "|" and top.arms and not top.pattern:
        top.pattern = True
        return 1
    elif tok == "->":
        top.pattern = False
    return 1 if tok == "if" else 0


def branches(text: str) -> int:
    """How many branches a blanked body holds."""
    stack = [Level("")]
    return sum(step(tok, stack) for tok in TOKEN.findall(text))


def functions(src: str) -> list[Function]:
    """Every top-level function of one .ml source, in the order of the source."""
    lines = blanked(src).split("\n")
    return [Function(first + 1, name, end - first, branches("\n".join(lines[first:end])))
            for first, end, name in bindings(lines)]
