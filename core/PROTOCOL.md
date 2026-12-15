# The language pack protocol, version 1

The core knows nothing about any language. Work that needs a language goes to a pack: an external command that takes one JSON request and gives one JSON response.

## A pack on disk

A pack is a folder under `core/packs/` holding a `pack.json`:

```json
{"name": "python", "protocol": 1, "command": ["python3", "{pack}/pack.py"], "extensions": [".py"]}
```

- `command` is what the core runs. `{pack}` stands for the pack's own folder.
- `extensions` says which files the pack reads. The check asks every installed pack for the facts of the files with its extensions, and a project with none of them needs no pack. For the other verbs it lets the core pick a pack: the first pack one of whose extensions occurs under `<project>/<package>/` is used. `--pack NAME`, or `"pack": "NAME"` in `.p8/config.json`, overrides that.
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
  "config": { "...": ".p8/config.json as read, {} when there is none" },
  "files": ["shop/api/_impl/__init__.py"]
}
```

`files` is there for the verb `facts` alone.

The pack sets its own working directory. It must not rely on the directory it was started in.

## The response

Every response may carry `seconds`, the time the pack spent. The core measures the stage itself and does not rely on it.

### describe

Request: may be empty. Response:

```json
{"ok": true, "pack": "python", "protocol": 1, "verbs": ["describe", "facts", "test", "found", "faces"]}
```

The core does not call `describe` in v0. It is there for a person to run.

### facts

What is true of the files it is given, with no judgement. The pack reports. The core judges, in `Contract.judge`, so the rules are the same for every language. A pack never says whether a fact is a problem, never reads `config` to decide what to report, and knows nothing of who owns a file: the core reads that from the schematic.

`files` in the request names the files to read, relative to `project.root`. They are the files of the project with one of the pack's extensions that Git tracks or could take, and the pack builds no list of its own. `project.root` may be a folder that holds only some files of the project, laid out as it is: that is how a file is judged before it is shared.

```json
{"ok": true,
 "files": [
   {"path": "shop/api/_impl/__init__.py", "unparsed": null, "tests": 0,
    "imports": [
      {"name": "shop.orders.interface", "path": "shop/orders/interface.py", "fake": false},
      {"name": "json", "path": null, "fake": false}
    ],
    "functions": [
      {"line": 41, "name": "reserve", "untyped": [], "return_typed": true, "lines": 12, "branches": 3}
    ],
    "literals": [[7, "refs/heads/shop-log"]],
    "env": ["SHOP_MODE"],
    "said": "Take stock out of the store."}
 ]}
```

`ok` is true whenever the pack could do its work. There is one entry for each file asked about. The core refuses an answer that leaves one out, or an entry without one of its lists, because a file with no facts would pass every rule.

- `unparsed` is `null`, or one phrase saying why the pack could not read the file. Its lists are then empty.
- `tests` is the number of tests in the file, 0 for a file the language's test runner does not collect.
- `imports` has one entry for each import, in the order of the source. `name` is the imported name as written. `path` is the file of this project it names, or the folder when it names one, or `null` when it lands outside the project's own code. The Python pack reads a dotted name from the project root when it begins with the package, and from the package folder when it begins with something the package holds. A name that ends in `.interface` is always a file. `fake` says whether it brings in a fake.
- `functions` has one entry for each function or method, in the order of the source: `untyped` names the parameters that carry no type (empty when all do; a receiver such as `self` is not a parameter), `return_typed` says whether the return is typed, `lines` is the length from the first line of the definition to the last, and `branches` counts the places where control can go more than one way.
- `literals` has every string literal with its line. Comments and docstrings are none.
- `env` names the environment variables the file reads or sets by a literal name.
- `said` is the docstrings of its functions as one text: a clause that a test names there is a tested one. A language that has no docstrings leaves it out, and the whole file is read for it.
- `promises`, which a pack may leave out, maps each public name the file binds to what it promises, its signature as written. A put that removes or changes one changes the module's contract and asks for its contract lease; one only added breaks nobody. A file that does not parse promises one name, `<unparsed>`, which any change breaks.

The core reads the rest itself: the list of files, the lines of every text file, and the project's OCaml sources, whose types are the compiler's to judge. `core/src/contract/contract.mli` lists the rules it judges with.

### test

Run the project's gating tests.

```json
{"ok": true, "passed": 28, "failed": 0, "skipped": 0, "errors": 0, "failures": [], "tail": []}
```

`failures` holds test ids. `tail` holds the last lines of the runner's output when something failed, for a person to read.

### found

The files a project starts with in this language, for `p8 init`. The request adds `new`, the project's name when the project is new and empty when modules are added to one, and `modules`, each a pair of a module and its clause prefix.

```json
{"ok": true, "files": {"demo/store/interface.py": "..."}, "missing": []}
```

`files` maps each path to its text; init writes only those not there yet. `missing` holds a line for each thing the first build would lack, such as a test runner, said when the project is new.

### faces

The operations each module's interface declares, for the founding's acceptance screen. The request adds `modules`.

```json
{"ok": true, "faces": {"store": ["shelf(n: int) -> list[str]"]}}
```

## Where this is going

An optional `lint` verb would run the language's linter inside the `test` stage.
