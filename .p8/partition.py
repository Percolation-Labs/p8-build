"""Every tracked file belongs to exactly one module of the schematic. Prints the files that belong to none or to
more than one, and exits 1 if there are any. Jurisdiction is read from the schematic, never from a hand-written list."""
import fnmatch, json, subprocess, sys

s = json.load(open(".p8/schematic.json"))
files = subprocess.run(["git", "ls-files"], capture_output=True, text=True).stdout.split()
owners = lambda f: [m["id"] for m in s["modules"] if any(fnmatch.fnmatch(f, p) for p in m.get("paths", []))]
none = [f for f in files if not owners(f)]
many = [(f, owners(f)) for f in files if len(owners(f)) > 1]
for f in none:
    print("in no module: " + f)
for f, o in many:
    print("in %s: %s" % (" and ".join(o), f))
print("%d files, %d in no module, %d in more than one" % (len(files), len(none), len(many)))
sys.exit(1 if none or many else 0)
