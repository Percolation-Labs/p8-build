# P8 Build

Parallel development for hyperactive repositories. Many agents build in one workspace and push to one trunk without a queue.

This is v0. The core is a Python stand-in so the process can be tried today. The real core will not depend on Python.

## What is here

- `p8` is the command. Run it from inside a project, which is any folder holding `.p8/schematic.json`.
- `tools/p8.py` holds the board, claims, boxed commits, the schematic check, the audit and the event log. State lives in Git.
- `tools/plant_faults.py` plants one small fault at a time and records which tests catch it. Tests earn their place this way.
- `skills/` holds the rules agents follow: working in a box, spec commits, ADR pull requests and testing.
- `examples/shop/` is the first project built under the process. Five agents built its five modules at once in one working directory.

## Try it

    cd examples/shop
    ../../p8 board
    ../../p8 check
    ../../p8 audit
    ../../p8 clauses
    python3 -m pytest tests
    python3 ../../tools/plant_faults.py

## A project

- `.p8/schematic.json` is the source. It names the package, the modules, the arrows between them and the cards on the board.
- `.p8/config.json` sets the testing mode and the cap on tests for each surface.
- `<package>/<module>/interface.py` is a contract. `<package>/<module>/_impl/` is a box that one agent builds.
- `fakes/` holds in-memory fakes written from the contracts.

## Not here yet

- An init command that sets up a new project from a template.
- The book compiled from Git history.
- The schematic as a signed-off drawing.
- Boards for more than one project in a repository. Cards live under `refs/p8/cards/` for the whole repository.
