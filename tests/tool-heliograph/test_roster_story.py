# covers: tool-heliograph
"""Story of the roster: every agent says who it is and where it runs, on every machine, and a rename is no new agent."""
import getpass, socket, subprocess

from story_kit import designed, git, p8, run


def test_the_roster_crosses_machines_and_keeps_a_renamed_agent_one(tmp_path):
    """ROST-1: an agent announced on one machine is on the roster of another after p8 sync, with its name, role, place and start.
    With ROST-2, a new name is an alias of the same agent, and ROST-3, the place is only ever the label the agent typed."""
    a, origin, b = designed(tmp_path, origin=True), str(tmp_path / "origin.git"), str(tmp_path / "b")
    p8(a, "roster", "--agent", "coord2", "--role", "coordinator", "--at", "local")
    git(str(tmp_path), "clone", "-q", origin, b)
    p8(b, "roster", "--agent", "Ada", "--role", "builder", "--at", "cloud")
    p8(a, "sync")
    here, there = p8(a, "roster").splitlines(), p8(b, "roster").splitlines()
    assert here == there and len(here) == 2
    assert here[0].startswith("Ada: builder, cloud, started 20") and here[1].startswith("coord2: coordinator, local, started 20")
    p8(b, "sync"); p8(b, "roster", "--agent", "Toby", "--was", "coord2")  # ROST-2: role, place and start are carried over
    p8(a, "sync")
    assert p8(a, "roster").splitlines() == [here[0], here[1].replace("coord2:", "Toby (was coord2):")]
    p8(a, "roster", "--agent", "T3", "--was", "Toby")  # renamed twice, and both old names still lead to the one agent
    assert p8(a, "roster").splitlines()[1].startswith("T3 (was coord2, Toby): coordinator, local")
    r = run(a, "roster", "--agent", "coord2", "--role", "builder", "--at", "local")
    assert r.returncode == 1 and "coord2 is an earlier name of T3" in r.stderr  # an old name is nobody else's to take
    # ROST-3: nothing fills the place in, what cannot be a plain label is refused, and no record names this machine or its user
    assert "type where you run" in run(a, "roster", "--agent", "Bo", "--role", "builder").stderr
    for place in ("/home/someone", "me@example.com", "my-laptop.local", "~"):
        assert run(a, "roster", "--agent", "Bo", "--role", "builder", "--at", place).returncode == 1
    p8(a, "sync")
    said = subprocess.run(["git", "log", "--format=%an %ae %cn %ce %B", "-F", "--grep", '"kind": "roster"', "p8-board"], cwd=origin, capture_output=True, text=True).stdout
    assert said.count('"kind": "roster"') == 4 and "coord2 is a coordinator, local" in said
    assert socket.gethostname() not in said and getpass.getuser() not in said and "Bo" not in said
