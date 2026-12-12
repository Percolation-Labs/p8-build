#!/usr/bin/env python3
"""The Python language pack for the P8 Build core. See core/PROTOCOL.md.

Called as `pack.py <verb>` with one JSON request on standard input. Answers with one JSON object on
standard output. v0 is thin: each verb hands the work to a tool that already exists.
  check   -> tools/p8.py check
  test    -> pytest
  faults  -> tools/plant_faults.py
"""
import json, os, re, subprocess, sys, time

PROTOCOL = 1
VERBS = ["describe", "check", "test", "faults"]
HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.environ.get("P8_TOOLS") or os.path.normpath(os.path.join(HERE, "..", "..", "..", "tools"))


def run(args: list[str], cwd: str) -> subprocess.CompletedProcess:
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    return subprocess.run(args, cwd=cwd, capture_output=True, text=True, env=env)


def tool(name: str) -> str:
    path = os.path.join(TOOLS, name)
    if not os.path.exists(path):
        raise RuntimeError("cannot find %s. Set P8_TOOLS to the folder that holds it." % path)
    return path


def describe(req: dict) -> dict:
    return {"ok": True, "pack": "python", "protocol": PROTOCOL, "verbs": VERBS}


def check(req: dict) -> dict:
    r = run([sys.executable, tool("p8.py"), "check"], req["project"]["root"])
    lines = [l for l in r.stdout.splitlines() if l.strip()]
    if r.returncode == 0:
        return {"ok": True, "problems": []}
    if r.returncode != 1 or not lines:
        raise RuntimeError("p8.py check ended with code %d: %s" % (r.returncode, (r.stderr.strip() or r.stdout.strip())[-400:]))
    problems = []
    for l in lines:
        where, _, what = l.partition(": ")
        problems.append({"where": where, "what": what, "message": l})
    return {"ok": False, "problems": problems}


def pytest(extra: list[str], root: str) -> subprocess.CompletedProcess:
    return run([sys.executable, "-m", "pytest", "-q", "-p", "no:cacheprovider", *extra, "tests"], root)


def test(req: dict) -> dict:
    r = pytest(["-rfE", "--tb=short"], req["project"]["root"])
    lines = r.stdout.strip().splitlines()
    if r.returncode not in (0, 1):
        raise RuntimeError("pytest ended with code %d: %s" % (r.returncode, (r.stderr.strip() or r.stdout.strip())[-400:]))
    counts = {k: 0 for k in ("passed", "failed", "skipped", "errors")}
    for n, word in re.findall(r"(\d+) (passed|failed|skipped|errors?)", lines[-1] if lines else ""):
        counts["errors" if word.startswith("error") else word] = int(n)
    failures = sorted(set(re.findall(r"^(?:FAILED|ERROR) (\S+)", r.stdout, re.M)))
    return {"ok": r.returncode == 0, **counts, "failures": failures, "tail": lines[-25:] if r.returncode else []}


def faults(req: dict) -> dict:
    root = req["project"]["root"]
    r = run([sys.executable, tool("plant_faults.py")], root)
    if r.returncode:
        raise RuntimeError("plant_faults.py ended with code %d: %s" % (r.returncode, r.stderr.strip()[-400:]))
    gitdir = run(["git", "rev-parse", "--absolute-git-dir"], root).stdout.strip()
    with open(os.path.join(gitdir, "p8", "faults.json")) as f:
        planted = json.load(f)
    collected = pytest(["--collect-only"], root).stdout.splitlines()
    return {
        "ok": True,
        "faults": [{"module": p["file"], "kind": p["kind"], "line": p["line"], "killed_by": p["killed_by"]} for p in planted],
        "tests": sorted(l.strip() for l in collected if "::" in l),
    }


def main() -> int:
    verb = sys.argv[1] if len(sys.argv) > 1 else ""
    handlers = {"describe": describe, "check": check, "test": test, "faults": faults}
    t0 = time.time()
    try:
        if verb not in handlers:
            raise RuntimeError("unknown verb %r. This pack answers: %s" % (verb, ", ".join(VERBS)))
        raw = sys.stdin.read()
        req = json.loads(raw) if raw.strip() else {}
        if verb != "describe" and req.get("protocol") != PROTOCOL:
            raise RuntimeError("the request speaks protocol %r, this pack speaks %d" % (req.get("protocol"), PROTOCOL))
        out = handlers[verb](req)
    except Exception as e:  # every failure is answered in the protocol, never as a traceback
        print(json.dumps({"error": str(e)}))
        return 2
    out["seconds"] = round(time.time() - t0, 3)
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
