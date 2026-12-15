# covers: tool-heliograph, cli
"""Story of the heliograph module: the signal channel is shared by every project of a repository."""
import json, os, subprocess

from story_kit import designed, git, p8


def test_a_flash_keeps_every_other_flash(tmp_path):
    """BUS-7: a flash from one project removes no other project's flash and no other agent's, whichever flashes first."""
    a, origin, two = designed(tmp_path, origin=True), str(tmp_path / "origin.git"), str(tmp_path / "two")
    p8(a, "init", os.path.join(a, "shop"), "--package", "shop", "--modules", "till")  # a project nested in the first
    git(a, "add", "-A"); git(a, "commit", "-q", "-m", "a nested project")
    subprocess.run(["git", "push", "-q", "--no-verify", "origin", "main"], cwd=a, check=True, capture_output=True)
    git(str(tmp_path), "clone", "-q", origin, two)
    shop = os.path.join(two, "shop")
    for where, card, agent in ((a, "store", "Ada"), (shop, "till", "Sol")):
        p8(where, "init-board"); p8(where, "claim", card, "--agent", agent)

    def on_origin() -> list[str]:
        r = subprocess.run(["git", "ls-tree", "-r", "--name-only", "p8-now"], cwd=origin, capture_output=True, text=True)
        return r.stdout.split()

    p8(a, "progress", "store", "--agent", "Ada", "--step", "1", "--of", "2", "--note", "root first")
    p8(shop, "progress", "till", "--agent", "Sol", "--step", "1", "--of", "2", "--note", "nested second")
    assert on_origin() == ["a/Ada.json", "shop/Sol.json"]
    p8(a, "progress", "store", "--agent", "Ada", "--step", "2", "--of", "2", "--note", "root after nested")
    p8(shop, "progress", "till", "--agent", "Sol", "--step", "2", "--of", "2", "--note", "nested again")
    assert on_origin() == ["a/Ada.json", "shop/Sol.json"]
    count = subprocess.run(["git", "rev-list", "--count", "p8-now"], cwd=origin, capture_output=True, text=True).stdout
    assert count.strip() == "1"  # still one commit with no parent


def test_a_flash_is_seen_on_another_machine(tmp_path):
    """BUS-9: after p8 sync a machine shows the latest flash of each agent, made here or on another machine."""
    a, origin, b = designed(tmp_path, "store,orders", origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "claim", "store", "--agent", "Ada")
    git(str(tmp_path), "clone", "-q", origin, b)
    p8(b, "claim", "orders", "--agent", "Bob")

    def steps(where: str) -> dict[str, int | None]:
        return {h["card"]: h.get("step") for h in json.loads(p8(where, "status", "--json"))["agents"] if h.get("state") != "finished"}

    p8(b, "progress", "orders", "--agent", "Bob", "--step", "2", "--of", "5", "--note", "made on the second")
    p8(a, "progress", "store", "--agent", "Ada", "--step", "1", "--of", "3", "--note", "made on the first, after")
    p8(a, "sync"); p8(b, "sync")
    assert steps(a) == {"store": 1, "orders": 2} and steps(b) == {"store": 1, "orders": 2}
    p8(a, "progress", "store", "--agent", "Ada", "--step", "3", "--of", "3", "--note", "newer on the first")
    p8(b, "sync")
    assert steps(b) == {"store": 3, "orders": 2}  # the newer flash wins, and Bob's own is not lost
    r = subprocess.run(["git", "ls-tree", "-r", "--name-only", "p8-now"], cwd=origin, capture_output=True, text=True)
    assert r.stdout.split() == ["a/Ada.json", "a/Bob.json"]
