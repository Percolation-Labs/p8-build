"""Heliograph: say and hear on the record channel, and flashes on the signal channel that are not kept."""
from __future__ import annotations

import json, os, subprocess, sys, threading, time
from contextlib import contextmanager
from typing import Iterator
from dataclasses import fields

from p8lib.gitio import ENTRY, Args, Json, PROJECT, ZERO, git, identity, new_tree, now, tip
from p8lib.record import events, held_card, publish, typed
from p8lib.types import codec
from p8lib.types.event import Event as BoardEvent, EventProgress
from p8lib.types.flash import Flash
from p8lib.sync import SIGNAL_REMOTE, fetch_signal, has_origin, sync

# The record channel is the branch p8-board: one commit per message, kept for good. The signal channel is the branch
# p8-now: always exactly one commit with no parent, holding one small file per agent, overwritten and force-pushed.
# It never grows and it starts no build. A page can poll it for live progress.
# A flash is pushed by itself. A sync fetches origin's channel, and a reader takes the newest flash of each agent from
# what this device holds and what origin held, so a flash made on one device is seen on every other after a sync.
NOW = "refs/heads/p8-now"

def flashes_at(commit: str | None) -> dict[str, tuple[str, Json]]:
    """Every flash a commit of the signal channel holds: its path, with its blob and what it says."""
    if not commit:
        return {}
    out: dict[str, tuple[str, Json]] = {}
    # --full-tree: the channel is shared by every project of the repository, and a project may be a subfolder of it.
    # Without it Git lists only what lies under the folder the tool runs in, with paths cut to that folder.
    for line in git("ls-tree", "-r", "--full-tree", commit).stdout.splitlines():
        meta, path = line.split("\t")
        sha = meta.split()[2]
        if path.count("/") == 1 and path.endswith(".json"):  # <project>/<agent>.json, and nothing else is a flash
            out[path] = (sha, json.loads(git("cat-file", "-p", sha).stdout))
    return out

def latest_flashes(*commits: str | None) -> dict[str, str]:
    """The newest flash of each agent across these commits, as path and blob. A flash seen only here and a flash
    seen only on origin are both kept."""
    best: dict[str, tuple[float, str]] = {}
    for commit in commits:
        for path, (sha, flash) in flashes_at(commit).items():
            if path not in best or flash.get("t", 0) > best[path][0]:
                best[path] = (flash.get("t", 0), sha)
    return {path: sha for path, (_, sha) in best.items()}

def signals() -> dict[str, Json]:
    """The latest flash from each agent of this project, whichever device it was made on, as of the last sync."""
    newest = latest_flashes(tip(SIGNAL_REMOTE), tip(NOW))
    return {os.path.basename(p)[:-5]: json.loads(git("cat-file", "-p", sha).stdout) for p, sha in newest.items() if p.startswith(PROJECT + "/")}

def flash_text(agent: str, card: str, step: int, of: int, note: str) -> str:
    """One flash as the global type Flash writes it, at the millisecond as an event is, so the flash a command gives
    before its event never reads as a sign after it. A flash the type refuses stops the tool before it is pushed."""
    try:
        return codec.line(codec.decode(Flash, {"t": round(now(), 3), "agent": agent, "card": card, "step": step, "of": of, "note": note})) + "\n"
    except ValueError as e:
        sys.exit("p8: the flash cannot go on the signal: %s. A flash is the type Flash of core/types/flash.types." % e)

def signal(agent: str, card: str, step: int, of: int, note: str) -> None:
    """Overwrite this agent's flash. The channel is rewritten as a single commit and pushed over what was there."""
    fetch_signal()
    blob = git("hash-object", "-w", "--stdin", inp=flash_text(agent, card, step, of, note)).stdout.strip()
    for _ in range(50):
        old = tip(NOW)
        files = {**latest_flashes(tip(SIGNAL_REMOTE), old), "%s/%s.json" % (PROJECT, agent): blob}
        new = git("commit-tree", new_tree(None, files), "-m", "heliograph: the latest flash from each agent", env=identity("p8")).stdout.strip()
        if git("update-ref", NOW, new, old or ZERO, check=False).returncode == 0:
            if has_origin():
                git("push", "-q", "--force", "origin", NOW + ":" + NOW, check=False)
            return
        time.sleep(0.02)

BEAT_SECS = 45.0  # how often a long command flashes again, well inside the 10 minutes of flow.quiet_minutes

@contextmanager
def beating(agent: str, card: str, note: str) -> Iterator[None]:
    """Flash this agent's card again every BEAT_SECS while a long command runs, so a holder that is working never
    counts as quiet. The flash keeps the step the agent last gave; each beat is a p8 progress of its own process."""
    said = flashes_at(tip(NOW)).get("%s/%s.json" % (PROJECT, agent), ("", {}))[1]
    step, of = (said["step"], said["of"]) if said.get("card") == card else (1, 1)
    line = [sys.executable, ENTRY, "progress", card, "--agent", agent, "--step", str(step), "--of", str(of), "--note", note]
    done = threading.Event()
    beats = threading.Thread(target=lambda: [subprocess.run(line, capture_output=True) for _ in iter(lambda: done.wait(BEAT_SECS), True)], daemon=True)
    beats.start()
    try:
        yield
    finally:
        done.set()

def sayable() -> dict[str, set[str]]:
    """The kinds p8 say can put on the record, with the fields of each: every case of the type Event that is words
    from an agent, an agent and a text. Every other kind is written by the command that does what it records."""
    cases: dict[str, type] = next(f.metadata["cases"] for f in fields(BoardEvent) if "cases" in f.metadata)
    named = {kind: {f.metadata["json"] for f in fields(case)} for kind, case in cases.items()}
    return {kind: names for kind, names in named.items() if {"agent", "text"} <= names}

def said(a: Args, names: set[str]) -> dict[str, Json]:
    """The fields of one message: each word name=value whose name is a field of its kind, and the text, given with
    --text or as the other words. The text is given once."""
    pairs = [w.split("=", 1) for w in a.fields]
    given: dict[str, Json] = {p[0]: p[1] for p in pairs if len(p) == 2 and p[0] in names}
    words = [w for w, p in zip(a.fields, pairs) if not (len(p) == 2 and p[0] in names)]
    if words and a.text:
        sys.exit("p8: the text was given twice, with --text and as words. Give it once.")
    text = a.text or " ".join(words)
    if not text:
        sys.exit('p8: say what: p8 say %s --agent %s "<words>"' % (a.kind, a.agent))
    extra = {"to": a.to, "card": a.card}
    return {**given, **{k: v for k, v in extra.items() if v}, "agent": a.agent, "text": text}

def cmd_say(a: Args) -> None:
    """Publish one message on Heliograph, the message bus, on its record channel: a kind of words from an agent
    (note, steer, seen, finding, roster, verification, postmortem), its text given with --text or as words, and the
    fields of its kind as name=value. It is one commit on the bus branch."""
    kinds = sayable()
    if a.kind not in kinds:
        sys.exit("p8: no kind %r on the bus. p8 say takes one of: %s" % (a.kind, ", ".join(sorted(kinds))))
    publish(typed(a.kind, said(a, kinds[a.kind])).body)
    sync()
    print("said")

def cmd_hear(a: Args) -> None:
    """Read Heliograph's record channel: every message for this project, oldest first, narrowed by kind, by who it is for, or to the last few."""
    ev = events()
    if a.kind:
        ev = [e for e in ev if e["kind"] in a.kind.split(",")]
    if a.to:
        ev = [e for e in ev if e.get("to") in (a.to, "all")]
    for e in ev[-a.last:]:
        rest = {k: v for k, v in e.items() if k not in ("t", "kind", "project", "agent", "text")}
        stamp = time.strftime("%H:%M:%S", time.gmtime(e["t"]))
        print("%s %-9s %-9s %s %s" % (stamp, e["kind"], e.get("agent") or "-", e.get("text") or "", json.dumps(rest, sort_keys=True) if rest else ""))

def cmd_progress(a: Args) -> None:
    """An agent says how far along a card is: which step of how many, and a few words. The board shows it as a bar.
    With --minutes it declares how long the step will take: that goes on the record, so every machine reads it, and
    the card's lease runs at least until those minutes have passed, within flow.step_cap_minutes."""
    held_card(a.card, a.agent)
    signal(a.agent, card=a.card, step=a.step, of=a.of, note=a.note)
    print("flashed: %d of %d" % (a.step, a.of))
    if a.minutes is not None and a.minutes > 0:
        publish(EventProgress(a.agent, a.card, a.step, a.of, a.note, float(a.minutes)))
        print("declared: the lease on %s runs until this step of %d minutes has passed, however quiet you are, up to flow.step_cap_minutes" % (a.card, a.minutes))
