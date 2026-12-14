# covers: tool-export, tool-claim, tool-heliograph
"""The story of an agent that stopped: whoever is told of it reads the last thing the agent itself said."""
import json, os, subprocess, time

from story_kit import ENV, P8, clock, designed, p8

P8B = os.path.join(os.path.dirname(os.path.dirname(P8)), "core", "_build", "install", "default", "bin", "p8b")
BY_ITSELF = ("at work: p8 open", "verifying a commit", "delivering a pull request", "following the trunk",
             "waiting for what it was refused", "p8b build running")  # what a p8 up to 0.0.19 flashed in the agent's name


def out(a: str, *args: str, text: str | None = None) -> str:
    return subprocess.run(["git", "-c", "user.name=x", "-c", "user.email=x@x", *args], cwd=a, input=text, capture_output=True, text=True, check=True).stdout.strip()


def flash(a: str) -> dict:
    return json.loads(out(a, "show", "p8-now:a/Ada.json"))


def old_flash(a: str, minutes: float, note: str) -> None:
    """A flash as 0.0.19 writes one: it does not say who wrote it."""
    said = {"agent": "Ada", "card": "store", "note": note, "of": 5, "step": 2, "t": round(time.time() - 60 * minutes, 3)}
    blob = out(a, "hash-object", "-w", "--stdin", text=json.dumps(said) + "\n")
    inner = out(a, "mktree", text="100644 blob %s\tAda.json\n" % blob)
    out(a, "update-ref", "refs/heads/p8-now", out(a, "commit-tree", out(a, "mktree", text="040000 tree %s\ta\n" % inner), "-m", "now"))


def quoted(a: str, name: str) -> str:
    """The last words of Ada as p8 status and p8b watch give them, after seeing that they are the same."""
    r = subprocess.run([P8B, "watch", "--for", name + ",coordinator", "--once", "--project", a], capture_output=True, text=True,
                       env=dict(ENV, P8_OFFLINE="1"), timeout=60)
    watch = next(l for l in r.stdout.splitlines() if l.startswith("stopped: Ada on the card store"))
    status = next(l for l in p8(a, "status").splitlines() if l.startswith("Ada has stopped on store"))
    words = status.partition(". The last it said: ")[2]
    assert words and ". The last it said: %s. Wake it" % words in watch, (status, watch)
    return words


def test_a_stopped_agent_is_quoted_in_its_own_words(tmp_path):
    """SIGN-1: p8 status and p8b watch give the same last words of a stopped agent: its newest note, need, progress or flash, never
    words the tool flashed by itself, also those of a p8 up to 0.0.19. SIGN-2: a flash the tool writes by itself says what the
    command does in doing, and keeps the agent's own words in note with the time they were said."""
    with clock(-60):
        a = designed(tmp_path, "store,orders,till")  # made for this story alone, so its board began an hour ago
        p8(a, "claim", "store", "--agent", "Ada")
        p8(a, "progress", "store", "--agent", "Ada", "--step", "2", "--of", "5", "--note", "the shelf is built")
    mine = flash(a)
    with clock(-40):
        p8(a, "need", "demo/orders/interface.py", "--agent", "Ada", "--why", "a total")  # a command of hers, so the tool flashes by itself
    kept = flash(a)
    assert kept == {**mine, "t": kept["t"], "doing": "p8 need", "said": mine["t"]} and kept["t"] > mine["t"] + 1000
    assert quoted(a, "bo") == "it asked for demo/orders/interface.py: a total"  # said after the words the flash kept
    with clock(-30):
        p8(a, "progress", "store", "--agent", "Ada", "--step", "3", "--of", "5", "--note", "the total is in")
        p8(a, "progress", "store", "--agent", "Ada", "--step", "3", "--of", "5", "--doing", "following the trunk")  # one beat of a long command
    assert flash(a)["doing"] == "following the trunk" and quoted(a, "cy") == "step 3 of 5, the total is in"
    with clock(-25):
        p8(a, "say", "note", "--agent", "Ada", "--to", "Toby", "--text", "Delivered:\nwaits for the build")
    assert quoted(a, "dee") == "Delivered: waits for the build"
    for n, note in enumerate(BY_ITSELF):
        old_flash(a, 24 - n, note)
        assert quoted(a, "eve-%d" % n) == "Delivered: waits for the build", note
    p8(a, "progress", "store", "--agent", "Ada", "--step", "2", "--of", "5", "--doing", "following the trunk")
    assert "note" in flash(a) and flash(a)["note"] == "" and "said" not in flash(a)  # an old flash of the tool is never kept as hers
    old_flash(a, 12, "the last shelf is in")
    assert quoted(a, "flo") == "step 2 of 5, the last shelf is in"
