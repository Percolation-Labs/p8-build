"""The roster: who is at work, in which role and where, folded from what each agent announced on the record."""
from __future__ import annotations

import re, sys, time
from dataclasses import dataclass

from p8lib.gitio import Args
from p8lib.record import Event, SAY, events, publish
from p8lib.types.event import EventRoster
from p8lib.sync import sync

KIND = "roster"                 # the kind of message an agent announces itself with

ROLES: tuple[str, ...] = ("builder", "coordinator", "verifier")

LABEL = re.compile(r"[A-Za-z0-9][A-Za-z0-9 _-]{0,31}")  # no dot, slash or at sign, so no path, address or full host name fits

SAY[KIND] = "{text}"  # the subject of the commit is the sentence the announcement was made with

@dataclass(frozen=True)
class Identity:
    """One agent, whatever it has been called: the name it has now, the names it had before, its role, the label it
    gave for where it runs and when it started."""
    name: str
    aliases: tuple[str, ...]
    role: str
    at: str
    started: float

    def line(self) -> str:
        """The agent as the roster prints it."""
        was = " (was %s)" % ", ".join(self.aliases) if self.aliases else ""
        return "%s%s: %s, %s, started %s" % (self.name, was, self.role, self.at, time.strftime("%Y-%m-%d %H:%M UTC", time.gmtime(self.started)))

def announced(e: Event, known: list[Identity]) -> Identity:
    """The agent as one announcement leaves it, given what was known under its new name and its old one. A rename keeps
    the role, the place and the start unless it says otherwise. Announcing again under the same name is a new start."""
    name, was, t = str(e.get("agent")), e.get("was"), float(e.get("t") or 0)
    names = [n for i in known for n in (*i.aliases, i.name)] + ([str(was)] if was else [])
    first = known[0] if known else Identity(name, (), "no role given", "no place given", t)
    return Identity(name, tuple(n for n in dict.fromkeys(names) if n != name), str(e.get("role") or first.role),
                    str(e.get("at") or first.at), min([i.started for i in known], default=t) if was else t)

def by_name(ev: list[Event]) -> dict[str, Identity]:
    """Every name an announced agent has or had, with the one identity it leads to."""
    named: dict[str, Identity] = {}
    for e in ev:
        if e.get("kind") == KIND and e.get("agent"):
            one = announced(e, [named[n] for n in (str(e.get("was")), str(e["agent"])) if n in named])
            named.update({n: one for n in (one.name, *one.aliases)})
    return named

def identities(ev: list[Event]) -> list[Identity]:
    """The agents that announced themselves, each once under the name it has now."""
    return [i for n, i in sorted(by_name(ev).items()) if n == i.name]

def only_labels(*given: str | None) -> None:
    """Stop at a name or a place that is not a plain label, before anything of it reaches the public record."""
    for label in given:
        if label is not None and not LABEL.fullmatch(label):
            sys.exit("p8: %r cannot go on the roster. A name or a place is a plain label of letters, digits, spaces, - and _, such as "
                     "local or cloud. The board is public: no host name, path or address." % label)

def role_and_place(a: Args, named: dict[str, Identity]) -> tuple[str, str]:
    """What an announcement says of its agent: what it was given, and for an agent already on the roster what it said
    before. The place is never worked out, only typed, because the record is public."""
    now, before = named.get(a.agent), named.get(a.was or a.agent)
    if now and now.name != a.agent and not a.was:
        sys.exit("p8: %s is an earlier name of %s. Announce yourself as %s, or choose a name nobody has had." % (a.agent, now.name, now.name))
    role, at = (a.role or before.role, a.at or before.at) if before else (a.role, a.at)
    if not role or not at:
        sys.exit("p8: %s is not on the roster yet, so say your role with --role and type where you run with --at, a label such as "
                 "local or cloud. Nothing fills it in for you." % (a.was or a.agent))
    return role, at

def announce(a: Args) -> None:
    """Put one announcement on the record."""
    if not a.agent:
        sys.exit("p8: say who you are: p8 roster --agent <you> --role builder --at local")
    only_labels(a.agent, a.was, a.at)
    sync()
    role, at = role_and_place(a, by_name(events()))
    text = "%s is a %s, %s" % (a.agent, role, at) + (", and was called %s" % a.was if a.was else "")
    publish(EventRoster(a.agent, text, at, role, a.was))

def cmd_roster(a: Args) -> None:
    """Who is at work: each agent once, with its role, where it says it runs, when it started and the names it had before.
    With --agent, --role and --at an agent announces itself, which each does once when it starts. With --agent and --was
    it takes a new name and stays the same agent. Where it runs is a label it types, such as local or cloud."""
    if a.role or a.at or a.was:
        announce(a)
    print("\n".join(i.line() for i in identities(events())) or "nobody has announced itself. An agent does when it starts: "
          "p8 roster --agent <you> --role builder --at local")
