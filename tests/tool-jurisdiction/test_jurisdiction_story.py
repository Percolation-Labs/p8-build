# covers: tool-jurisdiction, tool, tool-delivery
"""Story of the jurisdiction module: every file has one module, by a path or a folder and never a pattern."""
import os

from story_kit import p8, project, schematic


def test_every_file_belongs_to_one_module(tmp_path, monkeypatch):
    """SRF-5: p8 check fails when a tracked file belongs to no module or to more than one.
    With TXN-8, a new file no commit holds yet is judged like a tracked one, so a file that was never staged dodges nothing."""
    a = project(tmp_path)
    p8(a, "check")  # a new project has no hole and no pattern
    assert "module store, where card store (Ada) works, nobody has it open" in p8(a, "who", "demo/store/_impl/__init__.py")
    assert "a hole in the schematic" in p8(a, "who", "notes.txt")
    assert "files of the modules contracts, store." in p8(a, "who", "demo/store") and "files of the modules " in p8(a, "who", "demo")  # SRF-16: a folder is answered by its files
    assert "p8 extend store orders --agent Ada" in p8(a, "need", "demo/orders/_impl/total.py", "--agent", "Ada", "--why", "a total")  # nobody holds it, so Ada may
    monkeypatch.delenv("P8_NO_RECORD", raising=False)  # a clean copy sets it, and here the record is what is asked about
    p8(a, "check"); p8(a, "check", "--agent", "Eve")
    assert "schematic check" not in p8(a, "events") and "check" not in p8(a, "hear", "--kind", "check")  # CHK-26: who only looks writes nothing
    p8(a, "check", "--agent", "Ada")
    assert "check" in p8(a, "hear", "--kind", "check")
    with open(os.path.join(a, "notes.txt"), "w") as f:
        f.write("a file the schematic does not know\n")
    assert "notes.txt: in no module" in p8(a, "check", ok=False)
    schematic(a, lambda s: s["modules"][0]["files"].append("notes.txt"))
    p8(a, "check")
    schematic(a, lambda s: s["modules"][1]["files"].append("notes.txt"))
    assert "notes.txt: in more than one module (store and orders)" in p8(a, "check", ok=False)
    schematic(a, lambda s: s["modules"][1].update(files=[], homes=["demo/orders", "tests/orders", "docs/*"]))
    assert "module orders owns by a pattern (docs/*)" in p8(a, "check", ok=False)  # SRF-9
    schematic(a, lambda s: (s["modules"][1].update(homes=["demo/orders", "tests/orders"]), s["cards"][1].update(box=["demo/orders/_impl/*"])))
    assert "card orders has a box written by hand" in p8(a, "check", ok=False)
