"""Every tracked file belongs to exactly one module of the schematic. No patterns: a module lists a file by its
full path, or the file sits under one of the module's home folders, and the deepest home wins. Prints the files that
belong to no module or are claimed twice, and exits 1 if there are any, or if a wildcard appears in the schematic."""
import json, subprocess, sys

text = open(".p8/schematic.json").read()
s = json.loads(text)
files = subprocess.run(["git", "ls-files"], capture_output=True, text=True).stdout.split()


def owners(path: str) -> list[str]:
    listed = [m["id"] for m in s["modules"] if path in m.get("files", [])]
    if listed:
        return listed
    under = [(len(h), m["id"]) for m in s["modules"] for h in m.get("homes", []) if path.startswith(h + "/")]
    deepest = max((n for n, _ in under), default=0)
    return [i for n, i in under if n == deepest]


none = [f for f in files if not owners(f)]
many = [(f, owners(f)) for f in files if len(owners(f)) > 1]
wild = [w for m in s["modules"] for w in m.get("files", []) + m.get("homes", []) if any(c in w for c in "*?[")]
wild += [w for c in s["cards"] for w in c.get("box", [])]
for f in none:
    print("in no module: " + f)
for f, o in many:
    print("in %s: %s" % (" and ".join(o), f))
for w in wild:
    print("pattern or hand-written box: " + w)
print("%d files, %d in no module, %d in more than one, %d patterns" % (len(files), len(none), len(many), len(wild)))
sys.exit(1 if none or many or wild else 0)
