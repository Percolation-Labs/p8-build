"""Closing a need without a commit of its own: by the commit on the trunk that already answered it, or by the reason it is wanted no more."""
from __future__ import annotations

import sys, time

from p8lib.gitio import Args, Json, blob_at, git, is_ancestor, tip
from p8lib.record import Card, all_cards, record
from p8lib.sync import has_origin, sync
from p8lib.claim.taking import NO_PATH, blob, needs_file, taken_on
from p8lib.claim.waits import Need, needs_now

TRUNK = "refs/remotes/origin/main"  # the trunk on origin, as this clone last fetched it

def found_on(said: str) -> tuple[str, str | None]:
    """The full hash a name stands for in this clone, empty for none, and the tip of the trunk that holds it. With an
    origin the trunk is origin's: a delivery may make a commit that is only here again under another hash, and the
    record would then name one nobody can find."""
    sha = git("rev-parse", "-q", "--verify", "--end-of-options", said + "^{commit}", check=False).stdout.strip()
    trunk = tip(TRUNK) or tip("HEAD")
    return sha, trunk if sha and trunk and is_ancestor(sha, trunk) else None

def on_trunk(said: str) -> str:
    """The full hash of a commit the trunk holds, or the end of the command. Origin is asked for its trunk only when
    the trunk as this clone last saw it does not hold the commit."""
    sha, trunk = found_on(said)
    if not trunk and has_origin():
        git("fetch", "-q", "origin", "+refs/heads/main:" + TRUNK, check=False)
        sha, trunk = found_on(said)
    if trunk:
        return sha
    if not sha:
        sys.exit("p8: no commit %s in this clone or on the trunk. Nothing was closed. Check the hash." % said)
    if is_ancestor(sha, tip("HEAD") or sha):
        sys.exit("p8: the commit %s is not on origin's trunk yet, and its hash may change when it is delivered. Nothing was closed. "
                 "Close the need once it has landed." % sha[:8])
    sys.exit("p8: the commit %s is not on the trunk, so it answers nothing there. Nothing was closed." % sha[:8])

def open_need(nid: str, found: list[Need], cards: dict[str, Card], agent: str) -> Need:
    """The need of this name, if it can be closed: it stands open, and no other agent has the card it was taken onto in hand."""
    named = [n for n in found if n.id == nid]
    if len(named) != 1:
        sys.exit("p8: %s. Nothing was closed. p8 needs --all lists the ids." % ("no need " + nid if not named else nid + " names more than one need"))
    n = named[0]
    if n.settled:
        sys.exit("p8: %s is closed already: %s. Nothing was closed." % (nid, n.state))
    c = cards.get(n.card or "", {})
    if c.get("status") in ("doing", "waiting") and c.get("owner") not in (None, agent):
        sys.exit("p8: %s is on card %s, in the hands of %s, who answers it. Nothing was closed. Tell them: p8 say note --agent %s --to %s --text \"...\"" % (
            nid, n.card, c["owner"], agent, c["owner"]))
    return n

def words(n: Need, commit: str | None, why: str | None) -> str:
    """What the agent that asked is told."""
    how = "answered by the commit %s, %s" % (commit[:8], git("log", "-1", "--format=%s", commit).stdout.strip()) if commit else "closed: %s" % why
    asked = n.why if len(n.why) <= 100 else n.why[:97] + "..."
    return "your need %s on %s (%s) is %s" % (n.id, n.path or NO_PATH, asked, how)

def close(nid: str, agent: str, commit: str | None, why: str | None) -> Need:
    """Write one closing beside the take of the need, in the one board commit that tells the agent that asked. It is
    read again and tried again when another writer moved the needs of that file first, here or on origin."""
    for _ in range(20):
        n = open_need(nid, needs_now(), all_cards(), agent)
        sha, held = taken_on(n.path)
        at = round(time.time(), 3)
        mine: dict[str, Json] = {"by": agent, "at": at, **({"commit": commit} if commit else {"why": why})}
        entry = {**held.get(n.key, {"by": agent, "card": None, "at": at}), "closed": mine}
        name = needs_file(n.path)
        if record("note", _files={name: blob({"path": n.path, "taken": {**held, n.key: entry}})},
                  _unchanged={name: sha}, agent=agent, to=n.agent, text=words(n, commit, why)):
            sync()  # if another device changed the needs of this file first, my closing is dropped here
            if taken_on(n.path)[1].get(n.key, {}).get("closed") == mine:
                return n
        time.sleep(0.05)
    sys.exit("p8: could not close %s, the board kept changing" % nid)

def close_needs(a: Args) -> None:
    """Close needs that want no new commit: with --commit, by the commit on the trunk that already answered them, or
    with --why, by the reason they are wanted no more. Give one or the other. The board keeps it, p8 needs --all shows
    it, and each agent that asked is told on the bus. A need on a card in another agent's hands is theirs to answer."""
    why = (a.why or "").strip()
    if bool(a.commit) == bool(why):
        sys.exit("p8: say what closes the need: --commit <hash>, the commit on the trunk that answered it, or --why \"<reason>\", and not both.")
    sync()
    commit = on_trunk(a.commit) if a.commit else None
    ids = list(dict.fromkeys(a.needs))
    found, cards = needs_now(), all_cards()
    for nid in ids:
        open_need(nid, found, cards, a.agent)  # every need is judged before the first is closed
    for nid in ids:
        n = close(nid, a.agent, commit, why)
        print("closed %s, %s. %s is told." % (nid, "answered in %s" % commit[:8] if commit else why, n.agent))
