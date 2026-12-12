"""Stories of needs: read by file, taken in one step by one taker, and closed by a commit that answers them."""
import json, os, subprocess, sys

from story_kit import ENV, P8, designed, p8, run

FILE = "demo/orders/interface.py"


def test_needs_on_a_file_are_taken_once_and_a_card_is_opened(tmp_path):
    """NEED-1: every need on a file is taken in one step by exactly one taker, and a card is opened for the owning module nobody holds."""
    a = designed(tmp_path, "store,orders", origin=True)
    b = os.path.join(str(tmp_path), "b")
    subprocess.run(["git", "clone", "-q", os.path.join(str(tmp_path), "origin.git"), b], check=True, capture_output=True)
    p8(a, "need", FILE, "--agent", "Ada", "--why", "a total on an order")
    p8(a, "say", "need", "--agent", "Eve", "--text", "a need with words only")  # any record reads, whatever fields it has
    p8(a, "sync")
    p8(b, "need", FILE, "--agent", "Bram", "--why", "the total as text")
    listed = p8(b, "needs")
    assert "%s: module contracts, nobody holds it" % FILE in listed and "(no file named): in no module" in listed
    assert listed.index("Ada at") < listed.index("Bram at") and "3 needs on 2 files" in listed
    p8(a, "sync")  # both devices now read the same two needs, and both go for them
    racers = [subprocess.Popen([sys.executable, P8, "take", FILE, "--agent", who], cwd=cwd, stdout=subprocess.PIPE, text=True, env=ENV)
              for cwd, who in ((a, "Cora"), (b, "Dov"))]
    said = [r.communicate()[0] for r in racers]
    assert sorted(r.returncode for r in racers) == [0, 3], said
    won, lost = (said[0], said[1]) if racers[0].returncode == 0 else (said[1], said[0])
    taker = "Cora" if racers[0].returncode == 0 else "Dov"
    assert "took 2 needs on %s for %s" % (FILE, taker) in won and "opened card needs-contracts" in won
    assert "taken by %s on card needs-contracts" % taker in lost
    assert FILE not in p8(a, "needs") and "[taken by %s on card needs-contracts]" % taker in p8(a, "needs", "--all")
    assert "[needs 2, answered 0]" in p8(a, "board")


def test_an_answers_line_on_the_card_closes_a_need(tmp_path):
    """NEED-2: a taken need is closed by a commit on its card that carries an Answers line naming the agent who asked."""
    a = designed(tmp_path, "store,orders")
    p8(a, "claim", "store", "--agent", "Ada")
    p8(a, "need", FILE, "--agent", "Ada", "--why", "a total on an order")
    p8(a, "need", FILE, "--agent", "Bram", "--why", "the total as text")
    assert "attached to card store" in p8(a, "take", FILE, "--agent", "Cora", "--card", "store")
    assert run(a, "take", FILE, "--agent", "Dov").returncode == 3
    with open(os.path.join(a, "tests", "store", "__init__.py"), "a") as f:
        f.write("# changed\n")
    p8(a, "commit", "store", "--agent", "Ada", "--no-verify", "-m", "store: an order has a total\n\nAnswers: Ada: a total on an order: taken in")
    everything = p8(a, "needs", "--all")
    assert "a total on an order [answered by Cora in" in everything and "the total as text [taken by Cora on card store]" in everything
    assert "[needs 2, answered 1]" in p8(a, "board")
    assert [c["needs"] for c in json.loads(p8(a, "export-board"))["cards"] if c["id"] == "store"] == [{"attached": 2, "answered": 1}]
    assert "Requests outside a box: 2" in p8(a, "retro")
