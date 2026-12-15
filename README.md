# P8 Build

P8 Build is a command-line tool for coordinating multiple coding agents on one project. It helps you turn a project brief into small pieces of work, gives each agent a defined area to change, and brings their work into a shared code history with local verification and a central build.

You use `p8` to set up a project, manage its work board, edit files and deliver changes. `p8b` runs the build and generates a project page showing agents, cards, dependencies and results. You bring the agents; P8 supplies the workflow and coordination tools.

For a hands-on walkthrough, see the [extended CLI guide](docs/cli.md). New projects also get a README with the commands they need.

## What happens in a project

A project starts with a brief. You decide what it should do, divide it into modules and define the interfaces between them. P8 records that design in a schematic: a map of the modules, their files and their allowed dependencies. Work is split into cards, each naming the modules it may change.

An agent claims a card and opens the files it needs. P8 gives it scratch copies to edit, so the shared folder contains finished work. The agent can try its changes alongside other agents' finished files before putting them into the workspace.

| Step | What happens |
| --- | --- |
| Found the project | `p8 init` creates the project files and board. Founding cards guide the brief, settings, contracts and design through review. |
| Take work | `p8 claim` assigns a card and its modules. Leases coordinate access to files and contracts. |
| Edit and try | `p8 open` provides scratch copies. `p8 try` runs them over a view of the latest finished work. |
| Share and commit | `p8 put` publishes finished edits together. `p8 commit` takes that card's files and verifies the committed work. |
| Deliver | `p8 verify` checks work locally. `p8 pr` pushes a branch whose decision is recorded as an ADR; it lands by rebase. |
| Build and inspect | `p8b build` checks the trunk, runs tests, traces breaks and writes a project site. |

Several agents can work on separate modules at once. The board shows who holds each card, what they are doing and what is blocking them. The project can also be explored by one person locally, without a hosting account.

## Install

With Homebrew:

```sh
brew tap percolation-labs/p8 https://github.com/Percolation-Labs/p8-build
brew install p8
p8 --version
p8b --version
```

Without Homebrew, fetch the install script and checksums of the newest accepted release, verify the script, then run it:

```sh
v=$(git ls-remote --tags --refs --sort=v:refname https://github.com/Percolation-Labs/p8-build 'accepted/v*' | tail -1 | sed 's|.*accepted/||')
curl -fsSLO "https://github.com/Percolation-Labs/p8-build/releases/download/$v/install.sh"
curl -fsSLO "https://github.com/Percolation-Labs/p8-build/releases/download/$v/SHA256SUMS"
grep ' install.sh$' SHA256SUMS | shasum -a 256 -c -
sh install.sh
```

The `accepted/v<version>` tag selects a release accepted on every supported platform. The installer checks the archive's SHA-256 and installs `p8` and `p8b` under `~/.local/bin`, or under `--prefix`. Add that bin directory to `PATH`. Pass `--version <version>` to select another release.

The Python entry layer needs Python 3.10 or newer. A Python project's tests need pytest in the `python3` on `PATH`; the [CLI guide](docs/cli.md#prepare-your-shell) shows an isolated environment.

## Start a real project

```sh
p8 init my-project --package myapp
cd my-project
p8 status --cards
p8 claim 1-brief --agent Ada
```

Starting with a name and no `--modules` creates founding cards for: brief, settings, soft contracts, schematic, interfaces, acceptance and first building cards. Each claim prints its instructions. Add modules while holding `4-schematic` with `p8 init . --modules store,orders,api`.

`p8 init . --accept` displays the founding for review. `p8 init . --accept "Your name"` records acceptance when the person agrees. The [guided founding walkthrough](docs/cli.md#found-a-real-project) explains the sequence and the difference from the quick scaffold.

## Try a local playground

Run this outside an existing repository, with the installed commands on `PATH`:

```sh
export P8_OFFLINE=1
p8 init p8-playground --package playground --modules store
cd p8-playground
p8 status --cards
p8 settings
p8 check
p8b build
```

This creates a Git repository, schematic, module contract stubs, tests, skills, settings and board. It does not create a working store. Stub contract tests may be skipped until `build()` exists; a green scaffold build is not evidence that your application is implemented.

Open `.p8/site/index.html` to explore the generated project view. Continue with the [first editing cycle](docs/cli.md#try-the-editing-cycle). `P8_OFFLINE=1` keeps this experiment local; unset it when you deliberately connect to origin.

## What the build tells you

`p8b build` runs five stages in order:

| Stage | Result |
| --- | --- |
| `check` | Checks file ownership, allowed dependencies, interfaces and quality limits against the schematic. |
| `scenarios` | Exercises scripted agents when the project has a scenario catalogue; otherwise skips this stage. |
| `test` | Runs the project's tests through its language pack. |
| `trunk` | Reports trunk history and traces a failing gate back to a commit, card and agent. |
| `site` | Writes the project view into `.p8/site/`. |

Checks, scenarios and tests gate the build; trunk and site report. Each stage also runs alone, such as `p8b site`. Open `.p8/site/index.html` to inspect the generated view. See the [core guide](core/README.md) for the stage protocol and implementation.

During development, `p8 check` checks shared files, `p8 test <module> --agent <name>` runs a module's tests, and `p8 check --clauses` lists the live behavior clauses. Use `p8 try` when you want a command to see scratch edits.

Local verification happens before delivery. Under this process, hosted pull requests merge without a build; the central build tests the resulting trunk. This repository's GitHub workflow builds both the shop example and P8 itself, exercises a packed release, records outcomes and publishes the site. Its configured `trunk-quiet` environment batches merges after five quiet minutes.

New projects do not inherit that hosting automation. Set it up separately using the [GitHub recipe](docs/hosts/github.md). `delivery.pull_requests` defaults to true, and the guard refuses a direct push to an existing remote main.

## Where the shared state lives

Git holds the code and the coordination history, so projects do not require a separate board service or database. P8 uses Git wherever it can and extends the workflow around it: ownership, coordination, verification and controlled publication. Git commands and established integrations are the first choice for version-control machinery.

| Record | What it holds |
| --- | --- |
| `.p8/schematic.json` | Modules, file ownership, allowed dependencies and the cards drawn in the design. |
| `.p8/config.json` | Settings that differ from the defaults; `p8 settings` shows effective values. |
| `p8-board` branch | Cards, claims and recorded events, synchronized through origin. |
| Commit messages | Behavior clauses, decisions and the card and agent behind a change. |
| `p8-builds` branch | The central build's recorded outcomes. |
| `p8-good` ref | The last clean trunk recorded by the central build. A local passing build does not advance it. |

## What is where

| Path | Responsibility |
| --- | --- |
| `p8` | Launcher; in this repository, normally runs a cached copy of the committed tool. |
| `tools/p8.py`, `tools/p8lib/` | Python entry layer, command parsing and remaining tool behavior; delegates many operations to `p8b`. |
| `core/src/cli/` | OCaml operations including init, claim, open, try, put, commit, follow and done. |
| `core/src/board/`, `core/src/lease/` | Git-backed board storage and synchronization; module, file and contract leases. |
| `core/src/contract/` | Judges ownership, dependencies, crossings and quality rules. |
| `core/src/registry/`, build stages | Registers and orders the `p8b` build stages. |
| `core/packs/python/` | Reports Python facts, runs pytest and supplies new-project files through the [pack protocol](core/PROTOCOL.md). |
| `core/site/`, `core/src/site/` | Read-only project view, schematic, board and build evidence. |
| `skills/`, `.p8/contracts/` | Agent procedures and the project's philosophy, language and design contracts. |
| `examples/shop/` | A separate example project exercising the process. |
| `tests/`, `core/test/`, `core/scenarios/` | Tool stories, core tests and scripted multi-agent scenarios. |
| `.github/workflows/`, `core/ci/`, `Formula/` | Hosted delivery, central builds, release acceptance and distribution. |

The root schematic also models shared `things` and `edges`: which module owns a resource, who reads, writes or runs it, and where global types cross boundaries. An `arrow` is an allowed import.

## Current implementation

This is v0; [`VERSION`](VERSION) names the current release. The OCaml core owns the master build and much of the operational CLI, including founding, claims, scratch edits, commits and delivery. The Python entry layer still handles command parsing and remaining behavior, and the Python language pack supplies source facts, pytest integration and new-project templates.

The migration into the core is ongoing. The [working-in-a-box guide](skills/working-in-a-box.md) describes the operating rules, and the [pack protocol](core/PROTOCOL.md) describes the boundary for language support.

## Work on this repository

Read [working in a box](skills/working-in-a-box.md) before editing. Build the core with `core/ci/setup.sh` (OCaml 4.14+, dune 3 and yojson); this also runs its tests. The tool stories run with `python3 -m pytest tests` and the shop's tests with `python3 -m pytest tests` from `examples/shop/`. During a card, run the checks owed by its surface.

The launcher uses `.git/p8/tool` so another agent's unfinished edits do not replace the running tool. Use `p8 try <card> --agent <name> -- <command>` to exercise scratch changes. `P8_TOOL=<commit or folder> ./p8 <command>` selects another tool when needed.
