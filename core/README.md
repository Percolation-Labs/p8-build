# The P8 Build core

`p8b` is the master builder. One command runs everything a build means, the same way on a laptop and on a GitHub runner. It is written in OCaml and knows nothing about any language: language work goes to a language pack through a small JSON protocol (`PROTOCOL.md`).

This is v0. It works end to end on `examples/shop`. The section "Real and stub" says what is finished and what is not.

## Build it

You need OCaml 4.14 or later, dune 3 and yojson. On Ubuntu 24.04:

    apt-get install -y ocaml-nox ocaml-dune libyojson-ocaml-dev ocaml-findlib

Then, from the repository root:

    core/ci/setup.sh

That builds `p8b`, runs the core's own tests and prints the folder to put on your `PATH` (`core/_build/install/default/bin`). By hand it is `dune build --root core @install` and `dune test --root core`.

## Run it

From inside a project, which is any folder at or below one that holds `.p8/schematic.json`:

    cd examples/shop
    P8_OFFLINE=1 p8b build

    check   PASS    0.25s  gates    schematic and code agree
    test    PASS    0.70s  gates    28 passed, 0 failed, 0 skipped
    faults  SKIP    0.00s  reports  skipped, slow. Run p8b build --faults
    book    PASS    0.01s  reports  4 chapters in .../examples/shop/.p8/book
    db      PASS    0.04s  reports  36 facts in .../.git/p8/facts/shop.jsonl
    site    PASS    0.03s  reports  3 files in .../examples/shop/.p8/site
    build shop PASS in 1.00s

Every stage runs even when an earlier one fails, so one build shows everything that is wrong. The exit code is 0 when every gating stage passed, 1 when one failed, 2 when the command could not start. A failed stage prints its details under its line.

Each stage also runs alone: `p8b check`, `p8b test`, `p8b faults`, `p8b book`, `p8b db`, `p8b site`. Options: `--faults`, `--project DIR`, `--pack NAME`, `--book-dir DIR`, `--site-dir DIR`, and `--print` for `book`. `p8b --help` lists them.

`P8_OFFLINE=1` is read by the Python tool under the pack. It stops that tool from talking to origin. The core itself never uses the network.

## The stages

| stage | gates | who does the work | what it does |
|---|---|---|---|
| `check` | yes | pack | The contract checks: no import across a missing arrow, no reaching behind an interface, the test cap for each surface, the quality limits. |
| `test` | yes | pack | Runs the project's tests. |
| `faults` | no | pack plants, core judges | Plants one fault at a time and records which tests catch it. The core then lists the faults no test caught and the tests that catch nothing of their own. About three minutes on the shop, so `build` skips it unless `--faults` is given. |
| `book` | no | core | Regenerates the book from Git history into `<project>/.p8/book/`: an index, the schematic, the live clauses grouped by prefix, and the acceptance stories (clauses whose id starts with `STORY` or `ACC`). |
| `db` | no | core | Rebuilds the facts file from Git history. |
| `site` | no | core | Writes a static, read-only view of the project into `<project>/.p8/site/`: one data file and one page that draws it. |

### The facts file

The database is one plain file of JSON lines in v0: `<git dir>/p8/facts/<project>.jsonl`. It is written whole on every build and never edited in place, so it can be deleted at any time. A real database can replace it later without changing where the facts come from. The facts:

- `agent`: one for each commit author on the trunk, with the number of commits and the first and last commit time.
- `card`: one for each card on the board, with who claimed it, when it was claimed and closed, the seconds between, and the number of commits.
- `test_run`: one for each test run recorded on the board, with module, exit code and seconds.
- `check_run`: one for each schematic check recorded on the board, with the number of problems.

### The site

`p8b site` writes three files into `<project>/.p8/site/`, or into `--site-dir`:

- `data.json` holds everything the core knows about the project.
- `data.js` assigns the same value to `window.P8_DATA`. A page opened from disk cannot fetch a local JSON file, so the page loads this one with a script tag.
- `index.html` is the page. It is one file with its styles and script inside it. It loads no library and asks no server for anything. It is read-only and runs nothing.

The page draws the schematic from the data, with each box coloured by the status of its card and labelled with its owner. A tap on a box shows its card, owner, clauses, tests and fault score. A tap on an arrow shows the two modules and the clauses of the contract being depended on. Below that are the board in three columns, the stages of the last build, the fault results, the agents, the acceptance stories, the clauses and the settings.

The page is kept as `core/site/index.html` and compiled into `p8b`, so the executable needs no file beside it to write a site.

The fields of the data:

| field | what it holds |
|---|---|
| `format`, `generated`, `commit` | the version of this shape, the UTC time of writing and the commit the site was built from |
| `project` | name, package, about, status and tiers from the schematic |
| `modules` | each module with layer, tier and prefix, and with its card, status and owner, its live clause ids, its recorded test runs, its tests and its fault score |
| `arrows` | each allowed dependency as `from` and `to` |
| `cards` | each card with its box, its status and owner from the board, when it was claimed and closed, and its commits |
| `agents` | each agent with commits on the trunk, claims, closed cards, test runs and when it was last seen on the board |
| `events` | the board's event log counted by kind, and every recorded test run |
| `clauses` | live clauses grouped by prefix with the module that owns each prefix, superseded clauses, and acceptance stories |
| `settings` | `.p8/config.json` as read |
| `build.stages` | the stages that ran before `site` in this build, with result, seconds, role and summary. Empty when `p8b site` runs alone |
| `faults` | the latest fault results: planted and caught for each module, the faults no test caught and the tests that catch nothing of their own. `null` until `p8b faults` has run |

The faults stage keeps its latest answer in `<git dir>/p8/facts/<project>.faults.json`. That file is what the site reads, so a build that skips the faults stage still shows the last results.

To serve the site, copy the folder to any static host. Nothing in it depends on GitHub. A team that wants it on GitHub Pages adds two steps to its own workflow after the build: `actions/upload-pages-artifact` with `path: <project>/.p8/site`, and `actions/deploy-pages` in a job with `pages: write` and `id-token: write`. This repository's workflow does not deploy it. It uploads the folder as a build artifact with the book and the facts.

## Local and runner are one process

`.github/workflows/p8-build.yml` runs on every push to main, on every pull request and by hand. The runner does this, in order:

1. Checks out the repository with its whole history.
2. `core/ci/setup.sh` installs OCaml, dune and pytest from the runner's own package manager when they are missing. That takes seconds. No compiler is built on the runner.
3. Runs `core/ci/setup.sh`, the script a developer runs. It installs the core's OCaml dependencies and pytest if they are missing, builds `p8b`, runs the core's tests, makes sure the `p8-board` branch exists locally, and puts `p8b` on the path.
4. Runs `p8b build` in `examples/shop` with `P8_OFFLINE=1`. This is the command a developer runs.
5. Uploads the book, the facts and the site as build artifacts.

What differs from a local run is installation and nothing else. The stage table is printed in the job log because `p8b` prints it everywhere. It also appears in the job summary because `p8b` appends the same table as Markdown to the file named by `GITHUB_STEP_SUMMARY` whenever that variable is set. Set it on a laptop and the same file is written.

The workflow has not run on GitHub yet. Verified on a laptop: the YAML parses, `core/ci/setup.sh` runs without opam, `p8b build` passes on the shop, and the summary file is written. First exercised on GitHub: the checkout and upload actions, the package install in the setup script, the fetch of `p8-board` into a fresh clone, and the upload of the two artifact paths, both of which sit in hidden folders.

## Layout

    core/
      bin/main.ml         the executable
      src/                the library, every module with its .mli
        jx                small JSON readers
        proc              run a command, read and write files
        schematic         .p8/schematic.json and .p8/config.json
        clause            clause lines and supersession (pure)
        git               the trunk's commits and the board's events
        pack              find a language pack and call it
        faults            test redundancy from planted faults (pure)
        stage             what a stage is, how it is timed and printed
        book              the chapters (pure) and writing them
        db                the facts (pure) and writing them
        site              the data of the site (pure) and writing it
        site_page         the page, compiled in from site/index.html
        project           one project on disk
        stages            the stages wired to a project
        cli               arguments, build, job summary
      test/               tests for the pure parts, run by dune test
      site/index.html     the page of the site
      packs/python/       the Python pack
      ci/setup.sh         make a machine ready
      PROTOCOL.md         the pack protocol

## Real and stub

Real, in OCaml:

- Finding the project, reading the schematic and the settings, refusing a schematic whose arrows or cards name a module that is not drawn.
- Reading clauses from `git log` with supersession. The rules match `tools/p8.py`.
- Reading board events from the `p8-board` branch. The core only reads the board. It uses the local branch, or `origin/p8-board` when there is no local one.
- `book`, `db` and `site`.
- Running stages, timing them, gating, the exit code and the job summary.
- The redundancy report from planted faults.

Thin, to be replaced:

- The Python pack hands every verb to a tool that already exists: `tools/p8.py check`, pytest and `tools/plant_faults.py`. So the arrow rule, the cap and the quality limits are still judged in Python. `PROTOCOL.md` says how they move into the core.
- Because `tools/p8.py check` records each check on the board, every `p8b check` adds one event to the local `p8-board` branch.
- There is no linter in the `test` stage.
- The pack is found beside the executable. There is no installed layout yet.

Not here:

- Board writes of any kind: claims, commits, sync. They stay in `tools/p8.py`.
- Clauses are read from the whole trunk, so a book for one project lists the clauses of every project in the repository.
- Test timings in the facts come from board events only. `p8b test` does not record its own run.
