"""Stories of needs: read by file, taken by one taker, one at a time or all at once, and closed by the line that answers them."""
import json, os, subprocess, sys

from story_kit import ENV, P8, designed, p8, run

FILE = "demo/orders/interface.py"


def asked(tmp_path) -> tuple[str, str]:
    """Two machines that have both read the same two needs on one file, and a need with words and no file."""
    a = designed(tmp_path, "store,orders", origin=True)
    b = os.path.join(str(tmp_path), "b")
    subprocess.run(["git", "clone", "-q", os.path.join(str(tmp_path), "origin.git"), b], check=True, capture_output=True)
    p8(a, "need", FILE, "--agent", "Ada", "--why", "a total on an order")
    p8(a, "say", "need", "--agent", "Eve", "--text", "a need with words only")  # any record reads, whatever fields it has
    p8(b, "need", FILE, "--agent", "Bram", "--why", "the total as text")
    return a, b


def race(a: str, b: str) -> tuple[str, str, str]:
    """Both machines go for the needs on the file at once: what the taker was told, what the other was told, and who took them."""
    racers = [subprocess.Popen([sys.executable, P8, "take", FILE, "--agent", who], cwd=cwd, stdout=subprocess.PIPE, text=True, env=ENV)
              for cwd, who in ((a, "Cora"), (b, "Dov"))]
    said = [r.communicate()[0] for r in racers]
    assert sorted(r.returncode for r in racers) == [0, 3], said
    won, lost = (said[0], said[1]) if racers[0].returncode == 0 else (said[1], said[0])
    return won, lost, "Cora" if racers[0].returncode == 0 else "Dov"


def named(a: str) -> dict[str, str]:
    """The name an Answers line gives each unclaimed need, by what the need asked for."""
    return {n["why"]: n["id"] for g in json.loads(p8(a, "needs", "--json")) for n in g["needs"]}


def said(everything: str, why: str) -> str:
    """Where the record says one need stands, as p8 needs --all prints it in brackets after what the need asked for."""
    return next(l.split(why, 1)[1].strip() for l in everything.splitlines() if why in l)


def answer(a: str, agent: str, message: str) -> None:
    """A commit on the card that changes the file the needs are about and carries the lines that answer them."""
    with open(os.path.join(a, FILE), "a") as f:
        f.write("# changed\n")
    p8(a, "commit", "needs-contracts", "--agent", agent, "--no-verify", "-m", message)


def apart(a: str) -> None:
    """NEED-3: one need of a file is taken on its own, one Answers line closes one need, and a line that names a need
    closes the need it names, so two needs from one agent on one card are answered apart, each with its own verdict."""
    p8(a, "need", FILE, "--agent", "Eve", "--why", "the total rounded")
    p8(a, "need", FILE, "--agent", "Eve", "--why", "the total in words")
    ids = named(a)
    took = p8(a, "take", FILE, "--agent", "Ada", "--need", ids["the total rounded"])
    assert "took 1 needs on %s for Ada: %s" % (FILE, ids["the total rounded"]) in took  # one need, not every need on the file
    left = p8(a, "needs")
    assert ids["the total in words"] in left and ids["the total rounded"] not in left
    assert run(a, "take", FILE, "--agent", "Ada", "--need", "n-000000").returncode != 0
    p8(a, "take", FILE, "--agent", "Ada")  # the rest of them, so both of Eve's needs are taken on the one card
    answer(a, "Ada", "orders: the total is money\n\nAnswers: Eve (%s): the total in words: refused, words belong to the client"
           % ids["the total in words"])
    everything = p8(a, "needs", "--all")
    assert said(everything, "the total in words").endswith(": refused]")  # the line named the newer need, and refused that one
    assert said(everything, "the total rounded") == "[taken by Ada on card needs-contracts]"  # one line closed one need
    answer(a, "Ada", "orders: the total is rounded to the penny\n\nAnswers: Eve: the total rounded: taken in")
    assert said(p8(a, "needs", "--all"), "the total rounded").endswith(": taken in]")


def test_needs_on_a_file_are_taken_once_and_closed_by_an_answer(tmp_path):
    """NEED-1: every need on a file is taken in one step by exactly one taker, and a card is opened for the owning module nobody holds.
    Merged with the stories of NEED-2 and NEED-3, because all three follow one need from asked to answered."""
    a, b = asked(tmp_path)
    listed = p8(b, "needs")
    assert "%s: module contracts, nobody holds it" % FILE in listed and "(no file named): in no module" in listed
    assert listed.index("Ada at") < listed.index("Bram at") and "3 needs on 2 files" in listed
    p8(a, "sync")  # both devices now read the same two needs, and both go for them
    won, lost, taker = race(a, b)
    assert "took 2 needs on %s for %s" % (FILE, taker) in won and "opened card needs-contracts" in won
    assert "taken by %s on card needs-contracts" % taker in lost
    assert FILE not in p8(a, "needs") and "[taken by %s on card needs-contracts]" % taker in p8(a, "needs", "--all")
    assert "[needs 2, answered 0]" in p8(a, "board")
    # NEED-2: a taken need is closed by a commit on its card that carries an Answers line naming the agent who asked
    p8(a, "claim", "needs-contracts", "--agent", "Ada")
    assert run(a, "take", FILE, "--agent", "Eve").returncode == 3
    answer(a, "Ada", "orders: an order has a total\n\nAnswers: Ada: a total on an order: taken in")
    everything = p8(a, "needs", "--all")
    assert "a total on an order [answered by %s in" % taker in everything and "the total as text [taken by %s on card needs-contracts]" % taker in everything
    assert "[needs 2, answered 1]" in p8(a, "board")
    assert [c["needs"] for c in json.loads(p8(a, "export-board"))["cards"] if c["id"] == "needs-contracts"] == [{"attached": 2, "answered": 1}]
    assert "Requests outside a box: 3" in p8(a, "retro")
    apart(a)
    assert "[needs 4, answered 3]" in p8(a, "board")
