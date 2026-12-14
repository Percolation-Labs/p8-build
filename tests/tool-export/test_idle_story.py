# covers: tool-export, tool-claim
"""The story of the cards that wait for an agent: everything that names them gives one list."""
import json, os, subprocess

from story_kit import ENV, P8, clock, designed, git, p8, schematic

P8B = os.path.join(os.path.dirname(os.path.dirname(P8)), "core", "_build", "install", "default", "bin", "p8b")


def watched(a: str, name: str) -> list[str]:
    """What p8b watch tells a coordinator who never listened here before, at its first look."""
    r = subprocess.run([P8B, "watch", "--for", name + ",coordinator", "--once", "--project", a], capture_output=True, text=True,
                       env=dict(ENV, P8_OFFLINE="1"), timeout=60)
    assert r.returncode == 0, r.stderr
    return r.stdout.splitlines()


def waiting(a: str, name: str) -> list[str]:
    """The cards that wait for an agent now, after seeing that p8 status, the fault lines of p8 board and p8b watch agree."""
    status: list[str] = json.loads(p8(a, "status", "--json"))["open_unheld"]
    board = [l.split()[4] for l in p8(a, "board").splitlines() if l.startswith("fault line") and "open and in nobody's hands" in l]
    watch = [l.split()[3] for l in watched(a, name) if "with nobody on it, past the" in l]
    assert status == board == sorted(watch), (status, board, watch)
    return status


def test_every_list_of_cards_that_wait_is_one_list(tmp_path):
    """IDLE-1: p8 status, the fault lines of p8 board and p8b watch name the same open cards at any moment: those that could be taken
    for longer than flow.card_minutes, a queued card and a founding card counted from when the last card before it got out of its way."""
    def drawn(s: dict) -> None:
        s["status"] = "Signed off in the story"
        first = [{"id": i, "module": "store", "title": i, "surface": ["store"]} for i in ("1-brief", "2-till", "6-acceptance", "7-first-cards")]
        shelf = {"id": "shelf", "module": "store", "title": "A shelf", "surface": ["store"], "contract": ["store"]}
        next(c for c in s["cards"] if c["id"] == "store")["contract"] = ["store"]
        s["cards"] = first + s["cards"] + [shelf]
    with clock(-60):
        a = designed(tmp_path, "store,orders,bills,rooms")  # made for this story alone, so its board began an hour ago
        schematic(a, drawn); git(a, "commit", "-q", "-am", "the cards"); p8(a, "init-board")
        p8(a, "claim", "store", "--agent", "Ada"); p8(a, "claim", "orders", "--agent", "Bram"); p8(a, "claim", "rooms", "--agent", "Cy")
    with clock(-7):
        p8(a, "hand-back", "store", "--agent", "Ada", "--why", "another takes it")  # shelf was queued behind it for 53 minutes
        p8(a, "park", "1-brief", "--why", "said already")
    with clock(-1):
        p8(a, "hand-back", "rooms", "--agent", "Cy", "--why", "another takes it")
    assert waiting(a, "dee") == ["bills"]  # open for an hour, and the only one that was free past ten minutes
    soon = [l for l in watched(a, "eve") if "soon past the 10" in l]  # told in that one wake, so none of them wakes anyone three minutes later
    assert sorted(l.split()[3] for l in soon) == ["2-till", "shelf", "store"], soon
    assert any("the card shelf has been free for 7 minutes and open for 60 with nobody on it" in l for l in soon), soon
    p8(a, "set", "flow.card_minutes", "5")
    assert waiting(a, "fay") == ["2-till", "bills", "shelf", "store"]
