# P8 Build

Parallel development for hyperactive repositories. Many agents build in one workspace and push to one trunk without a queue.

**The developer is a supervisor. Agents work on their own, on the basis of decisions already made. The default is never to wait. A wrong decision becomes a postmortem, not a reason to ask permission.**

**Tests never run on a pull request or a branch. Pull requests merge without a build. The trunk is built once, centrally, and a break is traced back to the commit that caused it. That is the hypothesis this project is trying to break.**

**No patterns. Who may touch what is never a hand-written list of file patterns. The schematic gives every file exactly one module, by its full path or by the folder it sits in. A card names modules and its box is those modules. A file that belongs to no module is a hole in the schematic and cannot be committed by anyone.**

This is v0. The core is a Python stand-in so the process can be tried today. The real core will not depend on Python.

## What is here

- `p8` is the command. Run it from inside a project, which is any folder holding `.p8/schematic.json`.
  In this repository it runs the tool of the last commit, from a copy under `.git/p8/tool`, so an edit to `tools/` changes nothing for other agents until it is committed. Run your own edit with `p8 try`, or with `python3 tools/p8.py`. `P8_TOOL=<commit or folder> ./p8 <command>` runs another tool, when the trunk's is broken.
- `tools/p8.py` holds the board, claims, boxed commits, the schematic check, the quality check and the audit. State lives in Git.
- The board is the branch `p8-board`: one file per card for each project and one commit per event. `p8 sync` brings it in step with origin, so any clone on any device sees who holds what. A claim that loses a race to another device is dropped and reported.
- `tools/plant_faults.py` plants one small fault at a time and records which tests catch it. Tests earn their place this way.
- `skills/` holds the rules agents follow: working in a box, supervision, soft contracts, code quality, spec commits, ADR pull requests and testing. `skills/packs/` holds the rules for one language. Python is the first.
- `core/` is the OCaml master builder, `p8b`. One command, `p8b build`, runs the contract checks, the tests, the fault planter, the book and the facts rebuild, the same way on a laptop and on a runner. Python sits behind a language pack.
- `docs/hosts/github.md` is a recipe for teams on GitHub. The process itself needs only Git.
- `examples/shop/` is the first project built under the process. Five agents built its five modules at once in one working directory.

## Install

With Homebrew:

    brew tap percolation-labs/p8 https://github.com/Percolation-Labs/p8-build
    brew install p8

Without Homebrew, fetch the install script and the sums of the newest accepted release, check the script against its sum, then run it. Never pipe it into a shell.

    v=$(git ls-remote --tags --refs --sort=v:refname https://github.com/Percolation-Labs/p8-build 'accepted/v*' | tail -1 | sed 's|.*accepted/||')
    curl -fsSLO "https://github.com/Percolation-Labs/p8-build/releases/download/$v/install.sh"
    curl -fsSLO "https://github.com/Percolation-Labs/p8-build/releases/download/$v/SHA256SUMS"
    grep ' install.sh$' SHA256SUMS | shasum -a 256 -c -
    sh install.sh

The first line asks Git for the newest release that was accepted on every platform, which carries the tag `accepted/v<version>`. The script finds it the same way and names it before it downloads anything. A release that was published and not accepted is never chosen. To install another one, pass `--version <version>`.

The script checks the download against its sha256 and installs nothing if they differ. `p8` and `p8b` land in `~/.local/bin`, or under the folder given with `--prefix`. Put that folder on your PATH.

## Start a project

    p8 init my-project --package myapp --modules store,orders,api

This writes the schematic, the settings, the skills, a contract stub and a box for each module, and the board. Fill in the contracts and the arrows, commit the design, then let agents claim cards.

## Settings

The process is parametric. A team chooses some things and the tool enforces the choice. `p8 settings` lists them and `p8 set <key> <value>` changes one.

- `delivery.merge`, default rebase. A pull request lands as its own commits on one line of history. `p8 follow` brings the workspace in step afterwards without touching a working file.
- `delivery.pull_requests`, default true. Main on origin moves only through a pull request written as an ADR. A pre-push hook refuses a direct push. `p8 pr` pushes the branch and refuses an ADR with a missing section.
- `testing.mode`, default after-interfaces. The other value is as-you-go.
- `testing.local_budget_secs`, default 60. `p8 verify` runs the check and the tests on your own machine inside that budget, and `p8 pr` refuses work that was not verified.
- `testing.cap_per_surface` and the `quality` limits.

## Supervising

An agent that meets something unclear decides, records it with `p8 decide` and carries on. `p8 retro` lists what to bring to the meeting between the supervisor and the agents: decisions made, requests outside a box, cards found occupied and breaks traced.

## When the tests break

`p8 find-break` uses Git bisect in a spare worktree to name the commit, the card and the agent that broke the tests.

## Try it

    cd examples/shop
    ../../p8 board
    ../../p8 check
    ../../p8 audit
    ../../p8 clauses
    python3 -m pytest tests
    python3 ../../tools/plant_faults.py

The acceptance story for P8 Build itself runs from the top: `python3 -m pytest tests`.

## A project

- `.p8/schematic.json` is the source. It names the package, the modules, the arrows between them and the cards still to be done. Beside the arrows it draws the rest of the topology: `things`, each shared thing with the one module that owns it (`{"id": "ref p8-board", "owner": "board"}`), and `edges`, a module that reads, writes or runs a thing (`{"from": "tool-record", "to": "ref p8-board", "does": "write"}`) or hands another module a value of a global type (`{"from": "tool-record", "to": "board", "carries": "type Card"}`). An arrow is still a plain import. Finished cards are on the board, `p8 board --all`, and in the book.
- `.p8/config.json` sets the testing mode and the cap on tests for each surface.
- `<package>/<module>/interface.py` is a contract. `<package>/<module>/_impl/` is a box that one agent builds.
- `fakes/` holds in-memory fakes written from the contracts.

## Not here yet

- The schematic as a signed-off drawing.

## Later

This is the one place for work that is not on the board.

- A database is an add-on. Everything is built from Git and that is pushed as far as it goes. A database may later make rebuilds fast or hold what Git cannot model. It is never the record.
- One command starts a new project in a healthy process from the first commit: schematic first, exact jurisdiction, settings, caps, rules, the trunk build and the site.
- The tool enforces a policy for acts that cannot be undone: a budget for spending and a stated rule for deleting and publishing.
- The name is P8 Build for now. Rundale is the leading candidate for a product name: the old Irish way of farming one field in common, where each family works its own strips and the strips are recut from time to time. Only a quick search was done, which found one unrelated game on GitHub.
