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

A pack that cannot do its work answers `{"error": "<one sentence>"}` and exits with a code other than 0. A test run with failures is not an error: the pack did its work. It answers with `"ok": false`.

## The request

Every verb gets the same request:

```json
{
  "protocol": 1,
  "verb": "facts",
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
{"ok": true, "pack": "python", "protocol": 1, "verbs": ["describe", "facts", "check", "test", "faults"]}
```

The core does not call `describe` in v0. It is there for a person to run.

### facts

What is true of the code, with no judgement. The pack reports. The core judges, in `Contract.judge`, so the rules are the same for every language. A pack never says whether a fact is a problem and never reads `config` to decide what to report.

```json
{"ok": true,
 "paths": ["shop/api/_impl/__init__.py", "tests/stock/test_contract.py"],
 "files": [
   {"path": "shop/api/_impl/__init__.py", "module": "api", "unparsed": null,
    "imports": [
      {"name": "shop.orders.interface", "target": "orders", "interface": true, "fake": false},
      {"name": "json", "target": null, "interface": false, "fake": false}
    ]}
 ],
 "tests": [
   {"path": "tests/stock/test_contract.py", "tests": 5}
 ],
 "texts": [
   {"path": "shop/stock/_impl/__init__.py", "lines": 88}
 ],
 "functions": [
   {"file": "shop/stock/_impl/__init__.py", "line": 41, "name": "reserve",
    "untyped": [], "return_typed": true, "lines": 12, "branches": 3}
 ]}
```

`ok` is true whenever the pack could do its work. All paths are relative to the project root.

`paths` names every file the check judges, source or not. The core finds the module of each from the schematic.

`files` has one entry for each source file under `<project>/<package>/`:

- `module` is the id of the schematic module the file belongs to, or `null` for a file of the package that lies in no module.
- `imports` has one entry for each import, in the order of the source. `name` is the imported name as written. `target` is the module of this project the import lands in, or `null` when it lands outside the project's own code. An import names a file, and the module it lands in is the module that owns that file: the dotted name is read from the project root when it begins with the package, and from the package folder when it begins with something the package holds, as the tool's own code under `tools/` does. `interface` says whether the import goes through the interface of `target`. `fake` says whether it brings in a fake.
- `unparsed` is `null`, or one phrase saying why the pack could not read the file. Such a file has no imports and no functions.

`tests` has one entry for each judged file that the language's test runner collects, wherever it sits, with the number of tests in it. The pack does not say which module a test gates. The core reads that from the schematic: the module whose home folder the file sits in, or else the module that lists it.

`texts` has one entry for each judged text file of the project, whatever it holds, with its number of lines. A file that is not text has no entry.

`paths`, `tests` and `texts` are drawn from one set of files: the files the project's own tool judges in its check. The Python pack asks `tools/p8lib` for that set and builds none of its own, so `p8b check` and `p8 check` cannot judge different files. It asks the same tool for the module of a file and for the module and the interface of each import, so neither can one import be resolved two ways. A folder below the root with a `.p8/schematic.json` of its own is another project, and its files are left out. `core/test/contract/equivalence.sh` runs with the core's tests and fails when the two verdicts differ.

`functions` has one entry for each function or method of the judged files, the package's Python and the project's OCaml alike: `untyped` names the parameters that carry no type (empty when all do; a receiver such as `self` is not a parameter), `return_typed` says whether the return is typed, `lines` is the length from the first line of the definition to the last, and `branches` counts the places where control can go more than one way. An OCaml function is a top-level binding, its types are the compiler's to judge, and so it is reported with no untyped parameter and a typed return.

All five lists are always sent, empty when there is nothing to report. The core refuses facts that lack one, because a rule with no facts would pass everything.

The pack reports paths, files, tests, texts and functions sorted by path, and functions within a file in the order of the source. The core keeps that order in its answer.

From these facts the core finds:

- a file that no module owns or that two own, and a schematic that gives files by a pattern,
- an import across a missing arrow,
- an import that reaches behind an interface, unless it is made by a composition module, which wires implementations,
- an import of a fake from built code,
- more gating tests on a module than `config.testing.cap_per_surface`, counted over all its test files,
- a text file longer than `config.quality.max_file_lines`, unless its kind is in `config.quality.uncapped_kinds`,
- a function that breaks `config.quality` (`typed`, `max_function_lines`, `max_branches`),
- a file the pack could not read.

### check (retired)

The old verb, in which the pack judged. Its response is `{"ok": false, "problems": [{"where": "...", "what": "...", "message": "..."}]}`. The Python pack still answers it, so the `check` stage works until it calls `Contract.check`. It is removed in the same change that moves the stage. A new pack does not implement it: a pack that judges is a second place for the rules.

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

An optional `lint` verb would run the language's linter inside the `test` stage.
