"""The record: the board branch, its messages and its cards. One commit per message."""
from __future__ import annotations

import hashlib, inspect, json, os, sys, tempfile
from typing import Callable

from p8lib.gitio import Json, OBJECTS, P8DIR, PROJECT, blob_at, git, is_ancestor, line_from, now, tip
from p8lib.check import core_says, installed_answers
from p8lib.types import codec
from p8lib.types.card import Card as BoardCard
from p8lib.types.event import Event as BoardEvent, EventBody

Card = dict[str, Json]          # one card as a reader holds it: what the global type Card writes, read back as JSON

Event = dict[str, Json]         # one event as a reader holds it: what the global type Event writes, read back as JSON

SEEN: list[Callable[[], str]] = []  # when the scratch space of each card in hand last changed here, as p8b's --worked
# reads it, for the state file the core writes in every board commit: only the tool can see it, and claim tells it

def card_path(cid: str) -> str:
    """Where a card is kept on the board branch."""
    return "%s/cards/%s.json" % (PROJECT, cid)

def card_text(data: Card) -> str:
    """A card as the global type Card writes it, one file on the board. A card the type refuses stops the tool before
    anything is written, so no shape but the one defined in core/types/card.types reaches the board."""
    try:
        return codec.pretty(codec.decode(BoardCard, data)) + "\n"
    except ValueError as e:
        sys.exit("p8: the card %s cannot go on the board: %s. A card is the type Card of core/types/card.types." % (data.get("id"), e))

def typed_files(files: dict[str, str]) -> dict[str, str]:
    """The files one message changes, with every card among them written as the type Card writes it, whoever made the
    blob. The record is the one writer of the board, so a card built by hand anywhere in the tool still goes through the type."""
    cards = "%s/cards/" % PROJECT
    out = dict(files)
    for path, sha in files.items():
        held = OBJECTS.read(sha) if path.startswith(cards) else None
        if held:
            out[path] = OBJECTS.write("blob", card_text(json.loads(held[2])).encode())
    return out

def folder(at: str | None, name: str, changed: dict[str, str] | None = None) -> dict[str, Json]:
    """Every JSON file directly in one folder of the board at a commit, by its name without .json. changed holds files
    of that folder the commit does not carry yet, as blobs, and each is read on top of it."""
    held = {f: sha for f, (_, sha) in OBJECTS.entries("%s:%s" % (at, name)).items()} if at else {}
    out: dict[str, Json] = {f[:-5]: json.loads(git("cat-file", "-p", sha).stdout) for f, sha in held.items() if f.endswith(".json")}
    for path, sha in (changed or {}).items():
        if os.path.dirname(path) == name and path.endswith(".json"):
            out[os.path.basename(path)[:-5]] = json.loads(git("cat-file", "-p", sha).stdout)
    return out

SAY: dict[str, str] = {
    "claim": "{agent} claimed {card}", "done": "{agent} closed {card}", "commit": "{agent} committed {commit} on {card}",
    "need": "{agent} asked for {path}", "take": "{agent} took {needs} needs on {path} for card {card}", "occupied": "{agent} found {holder} already on {card}",
    "test": "{agent} ran the {module} tests", "check": "schematic check, {violations} problems",
    "unowned_dirty": "{agent} saw changes in no box", "open": "card {card} opened",
    "setting": "setting {key} is now {value}", "pr": "pull request {name}: {title}",
    "break_found": "the break was traced to commit {commit}",
    "follow": "the workspace followed main on origin to {onto}",
    "decision": "{agent} decided: {what}", "note": "{agent}: {text}", "steer": "{agent} to {to}: {text}",
    "progress": "{agent} is at step {step} of {of} on {card}: {note}", "parked": "card {card} moved to the roadmap",
    "handed_back": "{agent} handed {card} back, held by {held_by}",
    "taken_back": "the commit {commit} by {agent} on {card} failed from a clean copy and was taken back",
    "extend": "{agent} asked to extend {card} into the module {module}, granted: {granted}",
    "rebox": "card {card} takes its box from its surface in the schematic", "verified": "{agent} verified the work locally in {secs}s", "retro": "retro held, {items} items reviewed"}

def typed(kind: str, fields: dict[str, Json]) -> BoardEvent:
    """One event as the global type Event reads it. A kind with no case, or a field the case does not have or types
    otherwise, stops the tool before anything is written."""
    given = {**fields, "t": round(now(), 3), "kind": kind, "project": PROJECT}
    try:
        slips = codec.extra(BoardEvent, given)
        if slips:
            raise ValueError("the field %s is not part of the type" % slips[0])
        return codec.decode(BoardEvent, given)
    except ValueError as e:
        sys.exit("p8: the event %s cannot go on the record: %s. An event is a case of the type Event of core/types/event.types." % (kind, e))

Unchanged = dict[str, str | None]  # files an event was made from, each with the blob it was read as, None for none

def publish(body: EventBody, _files: dict[str, str] | None = None, _unchanged: Unchanged | None = None) -> bool:
    """Add one event to the board, with any card files it changes, over a board where each file of _unchanged is still
    what it was read as. Returns False if one is not. The event is the global type Event and is written only as that
    type writes it."""
    ev = BoardEvent(round(now(), 3), PROJECT, body)
    return written(codec.encode(ev), codec.line(ev), _files or {}, _unchanged or {})

def record(kind: str, _files: dict[str, str] | None = None, _unchanged: Unchanged | None = None, **fields: Json) -> bool:
    """Add one event given by its kind and fields, read through the global type Event first. Returns False if refused."""
    return publish(typed(kind, fields).body, _files, _unchanged)

def subject(rec: Event) -> str:
    """What a board commit says of its event, in one line: the words stand whole in the event."""
    try:
        said = SAY.get(str(rec["kind"]), str(rec["kind"])).format(**rec)
    except KeyError:
        said = str(rec["kind"])
    return said.replace("\r", " ").replace("\n", " ")

def write_words(rec: Event, files: dict[str, str], unchanged: Unchanged) -> list[str]:
    """What p8b write is told of one event: who writes it, the files it changes and those it was made from."""
    seen = SEEN[0]() if SEEN else ""
    return (["write", "--author", str(rec.get("agent") or "p8")] + (["--worked", seen] if seen else [])
            + [w for f in typed_files(files).items() for w in ("--file", "%s=%s" % f)]
            + [w for path, blob in unchanged.items() for w in ("--unchanged", "%s=%s" % (path, blob or ""))])

def writes_here() -> None:
    """Hand the whole command to the installed release before it changes anything, where no p8b here writes the board.
    A command that changes something else before its first event asks this first."""
    if core_says(["write", "--can"], or_installed=True) is None:
        installed_answers(sys.argv[1:])

def written(rec: Event, line: str, files: dict[str, str], unchanged: Unchanged) -> bool:
    """Put one event, written as line by the type Event, on the board with the files it changes, every card among them
    through the type Card. p8b write makes the commit, with the state file it leaves, as it makes its own. Where no
    p8b here writes the board, the installed release does the whole command."""
    r = core_says(write_words(rec, files, unchanged), "%s: %s\n\n%s\n" % (PROJECT, subject(rec), line), or_installed=True)
    if r is None:
        installed_answers(sys.argv[1:])
    if r.returncode > 1:
        sys.exit("p8: the board was not written: %s" % r.stderr.strip())
    return r.returncode == 0

def event(kind: str, **fields: Json) -> None:
    """Add one message to the record that changes no card."""
    record(kind, **fields)

def shape(read: Callable[[str], list[Json]]) -> str:
    """What the rows kept for a reader were made by: the file that reader is written in, as it stands. Rows made by
    an older reading are read again instead of being trusted, so a change in what a row holds is never missed."""
    try:
        with open(inspect.getfile(read), "rb") as f:
            return hashlib.sha1(f.read()).hexdigest()[:12]
    except OSError:
        return "unknown"

def kept(name: str, at: str, keep: bool, read: Callable[[str], list[Json]]) -> list[Json]:
    """The rows a history holds up to a commit, read through a range of it. What was read is kept beside the repository
    with the commit it reached and what read it, so the next reader reads only what was added since, and the cost of a
    command does not grow with the age of the project. A history that was rewritten, or rows an older reading made, are
    read whole again. Nothing kept here is a record."""
    path = os.path.join(P8DIR, "%s-%s.json" % (PROJECT.replace("/", "-"), name))
    made = shape(read)
    try:
        with open(path) as f:
            had: Json = json.load(f)
    except (OSError, ValueError):
        had = {"at": None, "rows": [], "shape": made}
    if had.get("shape") != made:
        had = {"at": None, "rows": [], "shape": made}
    if had["at"] == at:
        return list(had["rows"])
    rows: list[Json] = had["rows"] + read("%s..%s" % (had["at"], at)) if had["at"] and is_ancestor(had["at"], at) else read(at)
    if keep:
        with tempfile.NamedTemporaryFile("w", dir=os.path.dirname(path), delete=False) as f:  # no process id: two containers share them
            json.dump({"at": at, "rows": rows, "shape": made}, f)
        os.replace(f.name, path)
    return rows

def events_in(commits: str) -> list[Event]:
    """The messages for this project in a range of the board's history, oldest first. The event is the last line of a
    commit's message that begins an object, whatever words stand above it."""
    out: list[Event] = []
    old, _, new = commits.partition("..")
    line = line_from(old, new) if new else None  # since the last event there are a few commits at most
    for message in git("log", "--reverse", "--format=%B%x00", commits).stdout.split("\x00") if line is None else line:
        found = [l for l in message.split("\n") if l.startswith("{")]
        if found:
            e = json.loads(found[-1])
            if e.get("project") == PROJECT:
                out.append(e)
    return out

def events(at: str | None = None, added: Event | None = None) -> list[Event]:
    """Every message on the record for this project, oldest first, as the board stands now or stood at a commit, with
    one more after them that no commit carries yet. Only the board as it stands is kept for the next reader: a commit
    that is not on the board yet may never be."""
    now = tip()
    at = at or now
    had: list[Event] = kept("events", at, at == now, events_in) if at else []
    return had + [added] if added else had

def held_now(agent: str) -> str | None:
    """The card this agent holds now. A run of the tool spends its processor seconds on the card its agent is on, so
    the event that records the run names that card instead of leaving it to be matched by a name and a time window."""
    return next((cid for cid, c in sorted(all_cards().items()) if c.get("status") == "doing" and c.get("owner") == agent), None)

def read_card(cid: str) -> tuple[str | None, Card | None]:
    """A card as the board holds it now, with the blob it was read from."""
    sha = blob_at(tip(), card_path(cid))
    if not sha:
        return None, None
    return sha, json.loads(git("cat-file", "-p", sha).stdout)

def refuse_done(cid: str, agent: str, c: Card) -> None:
    """Refuse to work on a card that is done, whoever closed it, and say how to go on. What others waited on and was
    reported as finished stays finished, so more work on it is a card of its own."""
    if c.get("status") == "done":
        sys.exit('p8: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that: '
                 'p8 cut <new-card> --module %s --title "..." --surface %s --agent %s' % (
                     cid, c.get("owner"), c.get("module"), ",".join(c.get("surface", [])), agent))

def held_card(cid: str, agent: str) -> tuple[str | None, Card]:
    """The card, if this agent has it in hand. The tool stops if it does not, or if the card is done."""
    sha, card = read_card(cid)
    if card is None or card.get("owner") != agent:
        sys.exit("p8: %s does not hold card %s" % (agent, cid))
    refuse_done(cid, agent, card)
    return sha, card

def write_card(cid: str, data: Card, old: str | None, kind: str, **fields: Json) -> bool:
    """Change a card only if it still is what the caller read. That is the claim."""
    sha = OBJECTS.write("blob", card_text(data).encode())
    return record(kind, _files={card_path(cid): sha}, _unchanged={card_path(cid): old}, card=cid, **fields)

def all_cards(at: str | None = None, changed: dict[str, str] | None = None) -> dict[str, Card]:
    """Every card of this project on the board, by id, as the board stands now or stood at a commit, with any card
    file that commit does not carry yet read on top."""
    return folder(at or tip(), "%s/cards" % PROJECT, changed)
