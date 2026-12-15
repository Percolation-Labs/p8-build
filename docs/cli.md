# P8 CLI: start a project and try the workflow

`p8` is the everyday command for projects, cards, edits and delivery. `p8b` is the OCaml core and master builder. Use `p8` for the editing workflow; use `p8b build` and its individual stages for build evidence and the project site.

This guide targets the commands in v0.0.25. Begin in a fresh folder outside any existing Git repository. Nothing in the local playground needs a hosting account.

## Prepare your shell

Install using the [main README](../README.md#install), then check:

```sh
p8 --version
p8b --version
python3 --version
```

Python 3.10+ is required by the entry layer. The project's tests run with the `python3` on `PATH`. Keep a virtual environment outside your project so its files do not become unowned project files:

```sh
python3 -m venv "$HOME/.venvs/p8-play"
. "$HOME/.venvs/p8-play/bin/activate"
python3 -m pip install pytest
python3 -m pytest --version
```

Git needs your usual `user.name` and `user.email` before it can record commits. Inspect them with `git config user.name` and `git config user.email`; configure your own identity if either is missing.

## Make a local playground

```sh
export P8_OFFLINE=1
p8 init p8-playground --package playground --modules store
cd p8-playground
p8 status --cards
p8 settings
p8 who playground/store/interface.py playground/store/_impl/__init__.py
p8 check
p8b build
```

`P8_OFFLINE=1` suppresses origin synchronization for the experiment. It does not make arbitrary commands you run through `p8 try` offline.

You should see a `store` card and the generated design modules `contracts`, `app` and `project`. The interface and its contract test belong to `contracts`; the implementation belongs to `store`. The scaffold contains a Protocol stub and a test that looks for `build()`, not a working application.

The first build can pass while the unimplemented module test is skipped. Inspect the test counts. A skipped test does not prove a module is complete, and `p8 done` requires passing evidence for the committed work.

The build writes `.p8/site/index.html`, `data.js` and `data.json`. Open the HTML file in a browser; it can load the snapshot directly from disk. `p8b site` regenerates only the site.

### Record the starting scaffold

The explicit `--modules` shortcut does not make the initial code commit. In this fresh, single-user playground only, record the files that init created before opening any card:

```sh
git add .p8 .gitignore README.md playground fakes tests
git commit -m "design: the initial playground scaffold"
```

This is initial repository setup. Once agents share the workspace, use `p8 commit`; do not use ordinary Git staging, checkout, stash or cleanup commands over their working files.

## Try the editing cycle

For this smoke exercise the store will expose a typed `build()` returning `1`. It demonstrates the mechanics, not a designed store contract. Use the founding process below for real behavior.

```sh
p8 roster --agent Ada --role builder --at local
p8 claim store --agent Ada
p8 open store playground/store/_impl/__init__.py --agent Ada
```

`open` prints the exact path of the scratch copy. Edit that printed path, creating its content as follows; do not edit the shared project path:

```python
"""A minimal store for the CLI playground."""


def build() -> int:
    """Return the playground's first value."""
    return 1
```

Then, from the project folder:

```sh
p8 try store --agent Ada -- python3 -m pytest tests/store -q
p8 try store --agent Ada -- p8 check
p8 progress store --agent Ada --step 1 --of 1 --note "build returns one"
p8 put store --agent Ada
p8 commit store --agent Ada -m "store: build returns one"
p8 test store --agent Ada
p8 done store --agent Ada
p8 status --cards --all
p8b build
```

`try` runs in a separate view containing your copies and other cards' finished files. `put` publishes the edited files together. `commit` takes the card's put files and verifies the committed work. `done` checks that the card has a commit and passing test evidence; it is not a substitute for remote delivery.

For a second small change, cut a new card; a done card stays done:

```sh
p8 cut store-next --module store --surface store --agent Ada \
  --title "Store has its next behavior" --accept "The new behavior is demonstrated"
p8 claim store-next --agent Ada
```

The cut itself records a schematic commit and opens the card. Change the title and acceptance to the actual behavior before using this in a real project.

## Found a real project

The recommended design-first path starts without modules. Run this in a different fresh parent folder:

```sh
p8 init my-project --package myapp
cd my-project
p8 status --cards
p8 claim 1-brief --agent Ada
p8 open 1-brief README.md --agent Ada
```

This path creates its initial commit automatically when it creates a new repository. Edit the printed scratch copy: make the first paragraph say what the product is and who it serves. Put and commit it through the card, then finish the card. Each claim prints the next step's full instructions.

| Card | Result |
| --- | --- |
| `1-brief` | A concrete product brief in the first paragraph of README.md; establish origin when preparing delivery. |
| `2-settings` | Review `p8 settings`; use `p8 set <key> <value>` for chosen changes. |
| `3-soft-contracts` | Project beliefs, vocabulary and design mockups under `.p8/contracts/`. |
| `4-schematic` | Modules, homes and arrows. While holding this card, run `p8 init . --modules store,orders,api`. |
| `5-interfaces` | Typed interfaces, fakes and contract tests, with clauses in commit messages. |
| `6-acceptance` | The person reviews and accepts the founding by name. |
| `7-first-cards` | Cut the first implementation cards from the accepted design. |

At `4-schematic`, add arrows through an opened copy of `.p8/schematic.json`. For example, `["orders", "store"]` permits orders to depend on store. Run `p8 check`, then bare `p8 init` to synchronize the board with the drawing. Follow the card's instruction to commit with `--leave-unowned`: the interface stubs belong to the next card.

At `6-acceptance`, show the review screen first:

```sh
p8 init . --accept
```

Only when the person agrees, record their actual name:

```sh
p8 init . --accept "Your name"
```

This writes the acceptance event and schematic status. Follow the printed instruction to commit it on the acceptance card. Later founding work cannot be claimed before this acceptance. Do not treat the predeclared-module playground as a substitute for reviewing a real project's design.

## Everyday commands

Run these inside the project, or use `p8 <command> -C /path/to/project ...`.

| Task | Command |
| --- | --- |
| See current work / all cards | `p8 status --cards` / `p8 status --cards --all` |
| Identify ownership | `p8 who <path>...` |
| See settings / change one | `p8 settings` / `p8 set <key> <value>` |
| Inspect live clauses | `p8 check --clauses [module-or-prefix]` |
| Grow a held surface | `p8 claim <card> --module <module> --why "..." --agent Ada` |
| Record an outside need | `p8 need <path> --why "..." --agent Ada` |
| Inspect outstanding needs | `p8 needs` |
| Give up opened files | `p8 open <card> <path>... --close --agent Ada` |
| Wait for an occupied file | `p8 open <card> <path> --wait --agent Ada` |
| Hand a card back | `p8 park <card> --open --why "..." --agent Ada` |
| View parked work | `p8 status --parked` |
| Record a decision | `p8 say note --agent Ada --text "The choice and why"` |
| Read messages | `p8 hear --to Ada --last 5` |
| Synchronize the board | `p8 sync` |
| Verify committed work | `p8 verify --agent Ada` |

Use `p8 progress <card> --agent Ada --step K --of N --note "..."` as work advances. Before a long think, add `--minutes M`; progress can hold leases for a declared period, subject to the tool's limit. A silent holder's leases eventually expire. Long tool operations send their own heartbeats.

`p8 <command> --help` describes command arguments. `p8 init <directory> --help` shows the founding usage. `p8b --help` lists the core's stages and additional operations; most people need only the `p8` wrappers and build stages.

## Connect and deliver when ready

The playground can remain local. When preparing a real project for shared work, unset the offline flag and establish an origin:

```sh
unset P8_OFFLINE
# Use an empty remote repository you control:
git remote add origin <repository-url-or-bare-repository-path>
git push -u origin main
p8 sync
```

That initial push establishes an empty origin's main. Later direct pushes to main are refused while `delivery.pull_requests` is true. A bare Git repository works as origin; GitHub is optional. Do not run the initial push against an existing unrelated remote history.

Write an ADR body in a file outside the repository, with text under each heading:

```markdown
# ADR: the decision

## Context
What forced the decision.

## Decision
What changes and why.

## Consequences
Affected modules and clauses.

## Alternatives rejected
What was considered and why it lost.
```

Deliver with the actual file path:

```sh
p8 verify --agent Ada
p8 pr first-change --title "ADR: the decision" --body /path/outside/project/adr.md
```

`p8 pr` pushes the `pr/first-change` branch carrying the decision. Open and merge the host's pull request by rebase, then run `p8 follow`. A new project does not automatically inherit this repository's GitHub auto-merge and central build workflows; configure them using the [host recipe](hosts/github.md). With plain Git, the founding card describes landing the branch from a separate clone.

No tests run on hosted PRs under this process. Local verification runs before delivery; the central trunk build is the wider check. `p8b mark` and publication of build refs belong to that central process, not the playground.

## When something does not work

| Symptom | Next step |
| --- | --- |
| `p8` or `p8b` not found | Add the installed bin directory to `PATH`; check both version commands. |
| `No module named pytest` | Activate the environment used for the project and install pytest with that environment's `python3 -m pip`. |
| “Not inside a P8 Build project” | Change to the folder containing `.p8/schematic.json`, or initialize a fresh folder. |
| First card has no starting commit | With the explicit-module shortcut, record the initial scaffold before starting shared work. |
| File has no module | Correct ownership in the schematic through its owning card; do not work around the check. |
| File or contract is held | Read `p8 who`, take other work or use `open --wait`; do not overwrite the holder. |
| `try` sees changes but plain `check` does not | Plain `check` reads shared files; use `p8 try <card> --agent Ada -- p8 check` for scratch copies. |
| Tests skipped / `done` refused | Implement `build()`, run the module tests and commit the work; inspect the refusal's specific missing evidence. |
| Founding not accepted | Review with `p8 init . --accept`; record named acceptance when the person agrees. |
| No origin during delivery | Stay local with `P8_OFFLINE=1`, or deliberately configure an origin before delivery. |

For implementation details, see the [core README](../core/README.md) and [language pack protocol](../core/PROTOCOL.md). The copied `.p8/skills/` directory is the operating guide for agents on your new project.
