"""What the Python generated from the global types (core/types) is built on: reading a JSON value into a typed one,
refusing a field that is missing, mistyped or unknown, and writing it back. Hand-written once and used by every
generated type, so no other code reads or writes these shapes by hand. JSON is only the encoding, written as
json.dumps(sort_keys=True) writes it, which is how the core writes it too."""
from __future__ import annotations

import enum, json
from dataclasses import Field, field, fields
from typing import Any, Callable, TypeVar

T = TypeVar("T")
Load = Callable[[object], Any]
Dump = Callable[[Any], object]
Conv = tuple[Load, Dump]           # how one type is read from JSON and written to it

class Presence(enum.Enum):
    NEED = "need"                   # always there
    OPTIONAL = "optional"           # left out when there is none
    NULLABLE = "nullable"           # always there, null when there is none

def _is(kind: type, word: str) -> Load:
    """A reader that takes a value of one JSON kind and refuses any other, bool never standing for a number."""
    def load(v: object) -> object:
        if not isinstance(v, kind) or (kind is not bool and isinstance(v, bool)):
            raise ValueError("expected %s, got %s" % (word, json.dumps(v)))
        return v
    return load

def _number(v: object) -> float:
    """A float, read from an int as the same number, so a whole number is written 3.0 on every side."""
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        raise ValueError("expected a number, got %s" % json.dumps(v))
    return float(v)

def _same(v: Any) -> object:
    """A value written as it is."""
    return v

STR: Conv = (_is(str, "a string"), _same)
INT: Conv = (_is(int, "an int"), _same)
BOOL: Conv = (_is(bool, "true or false"), _same)
FLOAT: Conv = (_number, float)

def listof(conv: Conv) -> Conv:
    """A list of one type."""
    return (lambda v: [conv[0](x) for x in _is(list, "a list")(v)], lambda xs: [conv[1](x) for x in xs])  # type: ignore[union-attr]

def choice(cls: type[enum.Enum]) -> Conv:
    """One value of an enum, written as its word."""
    def load(v: object) -> enum.Enum:
        try:
            return cls(v)
        except ValueError:
            raise ValueError("expected one of %s, got %s" % (", ".join(str(m.value) for m in cls), json.dumps(v))) from None
    return (load, lambda e: e.value)

def nested(cls: type) -> Conv:
    """A value of a record type defined in the same file."""
    return (lambda v: decode(cls, v), encode)

def need(name: str, conv: Conv) -> Any:
    """A field that is always there."""
    return field(metadata={"json": name, "conv": conv, "presence": Presence.NEED})

def optional(name: str, conv: Conv) -> Any:
    """A field left out when there is none."""
    return field(metadata={"json": name, "conv": conv, "presence": Presence.OPTIONAL})

def nullable(name: str, conv: Conv) -> Any:
    """A field written as null when there is none."""
    return field(metadata={"json": name, "conv": conv, "presence": Presence.NULLABLE})

def tagged(tag: str, cases: dict[str, type]) -> Any:
    """The case of a tagged type: its fields sit beside the common ones, and the field tag names which case it is."""
    return field(metadata={"tag": tag, "cases": cases})

def _field(what: str, f: Field, d: dict[str, object]) -> object:
    """One field of an object, read as its type says."""
    name, presence = f.metadata["json"], f.metadata["presence"]
    if name not in d or (d[name] is None and presence is Presence.NEED):
        if presence is Presence.OPTIONAL:
            return None
        raise ValueError("%s: the field %s is missing" % (what, name))
    try:
        return None if d[name] is None and presence is not Presence.NEED else f.metadata["conv"][0](d[name])
    except ValueError as e:
        raise ValueError("%s: field %s: %s" % (what, name, e)) from None

def decode(cls: type[T], value: object, beside: tuple[str, ...] = ()) -> T:
    """A value of a generated type from what json.loads gave, or ValueError saying what was missing or mistyped. A
    field the type does not have is passed over: a newer writer may have added it, and adding a field never breaks a
    released reader. beside names the keys a tagged type's common fields and tag already took."""
    d = _is(dict, "an object")(value)
    assert isinstance(d, dict)
    plain = [f for f in fields(cls) if "tag" not in f.metadata]
    keys = {f.metadata["json"] for f in plain} | set(beside)
    case = [f for f in fields(cls) if "tag" in f.metadata]
    got = {f.name: _field(cls.__name__, f, d) for f in plain}
    for f in case:
        got[f.name] = _case(cls.__name__, f, d, tuple(keys))
    return cls(**got)

def extra(cls: type[T], value: object) -> list[str]:
    """The keys of what a writer gives that the type has no field for, so a writer is stopped where a reader would
    only pass over them: a key a writer names and the type lacks is a slip of the writer."""
    d = value if isinstance(value, dict) else {}
    found = {f.metadata["json"] for f in fields(cls) if "tag" not in f.metadata}
    for f in [f for f in fields(cls) if "tag" in f.metadata]:
        tag, case = f.metadata["tag"], f.metadata["cases"].get(d.get(f.metadata["tag"]))
        found |= {tag} | ({g.metadata["json"] for g in fields(case)} if case else set())
    return sorted(set(d) - found)

def _case(what: str, f: Field, d: dict[str, object], taken: tuple[str, ...]) -> object:
    """The case of a tagged value that its tag names."""
    tag = f.metadata["tag"]
    word = d.get(tag)
    if word not in f.metadata["cases"]:
        raise ValueError("%s: no case %s" % (what, json.dumps(word)))
    return decode(f.metadata["cases"][word], d, taken + (tag,))

def encode(obj: Any) -> dict[str, object]:
    """A value of a generated type as the object json.dumps writes."""
    out: dict[str, object] = {}
    for f in fields(obj):
        v = getattr(obj, f.name)
        if "tag" in f.metadata:
            word = next(w for w, c in f.metadata["cases"].items() if isinstance(v, c))
            out.update({f.metadata["tag"]: word, **encode(v)})
        elif v is not None:
            out[f.metadata["json"]] = f.metadata["conv"][1](v)
        elif f.metadata["presence"] is Presence.NULLABLE:
            out[f.metadata["json"]] = None
    return out

def read(cls: type[T], text: str) -> T:
    """A value of a generated type from its JSON text."""
    return decode(cls, json.loads(text))

def line(obj: Any) -> str:
    """One line, as an event sits in a commit body."""
    return json.dumps(encode(obj), sort_keys=True)

def pretty(obj: Any) -> str:
    """Indented by one, with no newline at the end, as a card file is written."""
    return json.dumps(encode(obj), sort_keys=True, indent=1)
