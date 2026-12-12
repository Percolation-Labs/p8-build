# The language pack protocol, version 1

The core knows nothing about any language. Work that needs a language goes to a pack: an external command that takes one JSON request and gives one JSON response.

## A pack on disk

A pack is a folder under `core/packs/` holding a `pack.json`:

```json
{"name": "python", "protocol": 1, "command": ["python3", "{pack}/pack.py"], "extensions": [".py"]}
```

- `command` is what the core runs. `{pack}` stands for the pack's own folder.
- `extensions` lets the core pick a pack for a project: the first pack one of whose extensions occurs under `<project>/<package>/` is used. `--pack NAME`, or `"pack": "NAME"` in `.p8/config.json`, overrides that.
- The core looks for packs in `$P8_PACKS`, else in the nearest `packs` folder at or above the `p8b` executable.

## A call

The core runs `<command> <verb>`, writes the request to standard input as one line of JSON, and reads the response from standard output. Standard error is free for the pack to use and is shown only when a call fails.

A call succeeds when the exit code is 0 and the output is a JSON object with no `error` field. Anything else fails the stage that made the call.

A pack that cannot do its work answers `{"error": "<one sentence>"}` and exits with a code other than 0. A check that finds problems, or a test run with failures, is not an error: the pack did its work. It answers with `"ok": false`.

## The request

Every verb gets the same request:

```json
{
  "protocol": 1,
  "verb": "check",
  "project": {"name": "shop", "root": "/abs/path/examples/shop", "repo": "/abs/path", "package": "shop"},
  "schematic": { "...": ".p8/schematic.json as read" },
  "config": { "...": ".p8/config.json as read, {} when there is none" }
}
```

The pack sets its own working directory. It must not rely on the directory it was started in.

## The response

Every response may carry `seconds`, the time the pack spent. The core measures the stage itself and does not rely on it.

### describe

Request: may be empty. Response:

```json
{"ok": true, "pack": "python", "protocol": 1, "verbs": ["describe", "check", "test", "faults"]}
```

The core does not call `describe` in v0. It is there for a person to run.

### check

Does the code agree with the schematic and the settings? One entry per problem.

```json
{"ok": false, "problems": [
  {"where": "shop/api/_impl/__init__.py", "what": "imports shop.store.interface but the schematic has no arrow api -> store",
   "message": "shop/api/_impl/__init__.py: imports shop.store.interface but the schematic has no arrow api -> store"}
]}
```

`ok` is true and `problems` is empty when all is well. The core reads `ok` and `message`. The problems a pack must find:

- an import across a missing arrow,
- an import that reaches behind an interface,
- an import of a fake from built code,
- more gating tests on a surface than `config.testing.cap_per_surface`,
- a function that breaks `config.quality` (`typed`, `max_function_lines`, `max_branches`).

### test

Run the project's gating tests.

```json
{"ok": true, "passed": 28, "failed": 0, "skipped": 0, "errors": 0, "failures": [], "tail": []}
```

`failures` holds test ids. `tail` holds the last lines of the runner's output when something failed, for a person to read.

### faults

Plant one small fault at a time in the built code and say which tests caught each.

```json
{"ok": true,
 "faults": [{"module": "stock", "kind": "cmp", "line": 41, "killed_by": ["tests/stock/test_contract.py::test_reserve"]}],
 "tests": ["tests/stock/test_contract.py::test_reserve", "..."]}
```

`killed_by` is empty for a fault no test caught. `tests` is every gating test, so the core can see a test that caught nothing at all. The core works out the redundancy itself: which faults went uncaught, and which tests caught nothing that another test did not also catch.

## Where this is going

In v1 the pack should report facts and the core should judge them. `check` would split into `imports` (for each file: its module and what it imports, already resolved to a module and whether it goes through the interface), `surfaces` (gating tests per surface) and `functions` (typing, length, branches). The arrow rule, the cap and the limits would then live once, in the core, for every language. An optional `lint` verb would run the language's linter inside the `test` stage.
