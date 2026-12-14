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

    check   PASS    0.10s    0.10c  gates    schematic and code agree
    test    PASS    0.52s    0.49c  gates    34 passed, 0 failed, 0 skipped
    faults  SKIP    0.00s    0.00c  reports  skipped, slow. Run p8b build --faults
    trunk   PASS    0.01s    0.01c  reports  clean. No p8-good branch yet
    book    PASS    0.07s    0.07c  reports  6 chapters in .../examples/shop/.p8/book
    db      PASS    0.05s    0.04c  reports  99 facts in .../.git/p8/facts/shop.jsonl
    site    PASS    0.11s    0.10c  reports  3 files in .../examples/shop/.p8/site
    build shop PASS in 0.85s clock, 0.82s cpu

Each stage gives two times: the seconds on the clock, and after them, marked `c`, the seconds it spent on the processor, its own and those of the commands it waited for. A machine running other work stretches the clock and not the processor, so a build is judged slow or fast on the second figure. The last line gives both for the whole build.

Every stage runs even when an earlier one fails, so one build shows everything that is wrong. The exit code is 0 when every gating stage passed, 1 when one failed, 2 when the command could not start. A failed stage prints its details under its line.

Each stage also runs alone: `p8b check`, `p8b test`, `p8b faults`, `p8b trunk`, `p8b book`, `p8b db`, `p8b site`. Three more commands are not stages: `p8b gate` runs only the gating stages, `p8b mark` records a build of the trunk in Git, and `p8b watch` waits for messages. Options: `--faults`, `--project DIR`, `--pack NAME`, `--book-dir DIR`, `--site-dir DIR`, and `--print` for `book`. `p8b --help` lists them, and so does `--help` after any command, as in `p8b build --help`. The stage commands and every option except `--project` are read from the stages themselves, so the help is always the list of what is built in.

`P8_OFFLINE=1` is read by the Python tool under the pack. It stops that tool from talking to origin. A build by the core never uses the network. `p8b watch` does, and with `P8_OFFLINE` set it watches the board of this clone alone.

## Wait for messages

    p8b watch --for coord,coordinator --once

A message on Heliograph is a commit on `p8-board`, so it can be written from any machine that can push. This process waits for the ones sent to the names after `--for`, or to all, and prints each on one line. The first name is who listens, the others are names it answers to as well. Whoever answers to `coordinator` also gets everything the agent name `supervisor` says, whoever it is addressed to, and a note with no addressee, so a wrong name loses nothing.

- Every 20 seconds, or `--every SECONDS`, it asks origin where the board is. It fetches only when the board moved. It takes about 7 MB of memory.
- What was written while the machine slept or nothing listened is handed over at the next start. The place is kept in this clone, in `refs/p8/watch/`. The very first start begins from now.
- For each message it writes a receipt to the board, `<name> has your message: ...`, so the sender sees on any device that it arrived. A receipt says that the message was handed over, not that it was acted on.
- Whoever answers to `coordinator` also gets one line, starting `idle:`, for each open card that nobody took within `flow.card_minutes`, by the rule `p8 status` and `p8 board` use: a card that was queued counts from when nothing stood before it. Cards past half of those minutes are told in the same wake. Each is told once for each time the card became free to take. What was told is kept in this clone, in `refs/p8/idle/`, and nothing is written to the board.
- With `--once` it ends after the first messages or idle cards. An agent that started it in the background is woken by that, reads them and starts it again. Without it, it goes on until it is stopped.
- It ends when the process that started it is gone, and a second listener for the same name in one clone is refused.

## The stages

| stage | gates | who does the work | what it does |
|---|---|---|---|
| `check` | yes | pack reports facts, core judges | The contract checks: no import across a missing arrow, no reaching behind an interface, the test cap for each module, the cap on the lines of every text file the tool's check judges, the quality limits for functions. |
| `test` | yes | pack | Runs the project's tests. |
| `faults` | no | pack plants, core judges | Plants one fault at a time and records which tests catch it. The core then lists the faults no test caught and the tests that catch nothing of their own. About three minutes on the shop, so `build` skips it unless `--faults` is given. |
| `trunk` | no | core | Counts the merges since the last clean trunk and, when a gate has failed, traces the break to a commit, a card and an agent. |
| `book` | no | core | Regenerates the book from Git history into `<project>/.p8/book/`: an index, the founding (`01-founding.md`: the brief as `README.md` stood at the founding, who accepted it and in what words, and the decisions made up to there, or a note that there is no recorded founding), then, as `02` to `05`, the schematic, the live clauses grouped by prefix, the acceptance stories (clauses whose id starts with `STORY` or `ACC`) and the decisions, read from the `Decision:` blocks of commit messages. A repository can hold several projects in one history. The book of one holds only its own clauses: a clause belongs to the project whose schematic lists its prefix, else to the project that holds the files its commit touched, else to the root project. The Decisions chapter is the same in every book of a repository, because a decision names no project. |
| `db` | no | core | Rebuilds the facts file from Git history. |
| `scenarios` | yes | core runs the tool | Scripted agents, each on its own clone of a shared bare origin, against the real `p8` and `p8b`: the catalogue in `core/scenarios/`. A broken invariant fails it; every other figure is a measurement. Skipped in a project with no catalogue. See below. |
| `site` | no | core | Writes a static, read-only view of the project into `<project>/.p8/site/`: one data file and one page that draws it. Served from its site, the page also follows the agents' progress live. |

### Adding a stage

A stage is one folder. It needs no edit to any other file of the core: no list of stages, no command list, no shared record of options and no shared test file.

1. Make the folder `core/src/<name>/` and write `<name>.ml` with an `.mli` in it. At its top level it calls `Registry.register` once, with its name, the stages it runs after, one line for the help, the options and flags it reads, whether it is opt-in, the flag under which its detail is its output, and `make`, which is given the project and the command line and returns the `Stage.t`. `core/src/check/check.ml` is the shortest example.
2. Put its tests in `core/test/<name>/` with a `dune` file of their own:

        (test
         (name test_<name>)
         (libraries p8core support))

   Every module's tests are built this way. `support` is `core/test/support/`: one way to check and one way to end. `dune test --root core` finds the folder by itself.
3. Draw the module in `.p8/schematic.json` with its two homes, `core/src/<name>` and `core/test/<name>`, and its arrows. Until then its files belong to no module and cannot be committed.

That is all. `p8b <name>` now runs it, `p8b build` runs it in its place, and `p8b --help` lists it with its options.

- Order comes from `after` and never from where a file sits. Where `after` leaves a choice, stages run in order of name.
- An option is read with `context.option "book-dir"` and a flag with `context.flag "print"`. Two stages may declare the same one, as `check`, `test`, `faults` and `trunk` all declare `--pack`. `Stages` holds what stages share, such as asking the language pack.
- An option is declared as three words: its name, what its value is called, and one line of help. `("book-dir", "DIR", "write the book here")` reads `--book-dir DIR` in the help. A flag is a name and a line of help.
- A stage whose entry says `opt_in = true` is skipped by `p8b build` unless the flag with the stage's name is given. The stage declares no such flag: it exists because the entry says opt-in. Asked for alone, the stage always runs. That is how `--faults` works.
- An entry names one of its flags as `raw`, or none. Run alone with that flag, the stage prints its detail and nothing else, so the output can be piped, and it should write nothing. `book` says `raw = Some "print"`, and that is how `p8b book --print` works. A stage that names none prints its line as always.
- The command line holds no convention about any stage. Everything it knows of one is in that stage's entry (`core/src/registry/registry.mli`).
- `p8b` is linked with `-linkall` (`core/bin/dune`), because nothing refers to a stage by name. Without it OCaml would leave the stage's file out of the executable and it would never register.

### Agents measured in scenarios

    p8b scenarios --set push          # S1 S2 S4 S5 S11, before every push
    p8b scenarios                     # the trunk set: those and S13, what p8b build runs
    p8b scenarios --set all --jobs 3  # the whole catalogue, nightly and for a release

A scenario file names the scratch project's modules and cards, each agent's steps with their times (claim, open and write, insert, put, commit, land, done, step, hand-back, stop, kill mid-put or mid-commit, offline, rebase-trunk) and what is expected at the end. Each scenario runs in a process and a world of its own. The run keeps a virtual now in the file `P8_CLOCK` names and jumps over idle time, so a 25-minute lease costs no seconds; `p8` and `p8b` read the time only through that seam (`Clock.now`, `gitio.now`).

Each scenario's metrics go to `<git dir>/p8/scenarios/<id>.json`: per agent the time from its first step to landing, the time blocked and on whom, time idle, refusals, failures with their first line, landed commits, board writes with the rounds of fetch and push they took; per scenario escapes and the time to the first named failure, orphaned files, lost work, live leases taken, real and processor seconds. Five invariants fail the stage: one holder of a file or contract, every trunk commit recorded (matched by patch id), no lost work, no stolen live lease, no stale decision. `--break NAME` breaks one on purpose after the run, and the stage then passes only if that invariant is reported.

### The facts file

The database is one plain file of JSON lines in v0: `<git dir>/p8/facts/<project>.jsonl`. It is written whole on every build and never edited in place, so it can be deleted at any time. A real database can replace it later without changing where the facts come from. The facts:

- `agent`: one for each commit author on the trunk, with the number of commits and the first and last commit time.
- `card`: one for each card on the board, with who claimed it, when it was claimed and closed, the seconds between, and the number of commits.
- `test_run`: one for each test run recorded on the board, with module, exit code and seconds.
- `check_run`: one for each schematic check recorded on the board, with the number of problems.
- `trunk_build`: one for each build of the trunk recorded on `p8-builds`, with the merges it covered, whether it broke, and the first bad commit, card and agent.

### The site

`p8b site` writes three files into `<project>/.p8/site/`, or into `--site-dir`:

- `data.json` holds everything the core knows about the project.
- `data.js` assigns the same value to `window.P8_DATA`. A page opened from disk cannot fetch a local JSON file, so the page loads this one with a script tag.
- `index.html` is the page. It is written as one file with its styles and scripts inside it. It loads no library, it is read-only and it runs nothing.

The page opens on Working now: each agent that is working or blocked, with its card, the minutes the card has been in hand, its latest step and when it last gave a sign, and the reason when it is blocked. An agent that holds a card and gives no sign is named in one line under the list. One line under the heading says where this comes from and how old it is: live from the board, with how long ago the state was written, or what the last build knew.

Under that, the page draws the schematic from the data, with each box coloured by the status of its card and labelled with its owner. A tap on a box shows its card, owner, clauses, tests and fault score. A tap on an arrow shows the two modules and the clauses of the contract being depended on. Below that are the board in three columns, the stages of the last build, the fault results, the agents, the acceptance stories, the clauses and the settings.

The first line of the page says when the data was built and from which commit. The second says whether the cards and their progress are live.

Each card on the board shows its status, its holder, its module with layer and tier, what that module uses and what uses it, and its surface: the modules the schematic names for the card, or its own module when it names none. A card in progress shows how long it has been in hand and its newest progress as a bar of step out of total, with the note, who flashed it and how long ago. Cards in play are shown in full. Done cards are folded into one line with their count.

#### Working now, read live

The tool writes the whole live state of a project to one file on the board branch with every board event: `<project>/state.json` on `p8-board`. The data says in its `state` field where that file is and whether it was there when the site was built.

- Opened from disk, the page shows the cards in progress as the build knew them, and says it is not live.
- Served from `<owner>.github.io/<repo>/`, and when the file was there at the build, it reads `https://raw.githubusercontent.com/<owner>/<repo>/p8-board/<project>/state.json` at once and then every 30 seconds.
- Served from anywhere else, add `?state=<address of state.json>` to the address.

From the state the page takes who is working, and the status, holder and progress of every card on the board and in the schematic. A card the build never saw is added. A read that fails changes nothing, and the line under the heading goes on counting the age of what is shown.

#### Live progress

Agents flash where they are with `p8 progress`. Each flash is one small file for the agent on the signal branch, `p8-now`, in the project's folder. The data names that branch, the folder and the agents to read in its `signal` field.

- Opened from disk, the page asks for nothing beyond its own `data.js`. It shows the progress the build recorded.
- Served over http or https from `<owner>.github.io/<repo>/`, it reads `https://raw.githubusercontent.com/<owner>/<repo>/p8-now/<project>/<agent>.json` for each agent of the signal, at once and then every 30 seconds.
- Served from anywhere else, add `?signal=<base url>` to the address. The page then reads `<base url>/<project>/<agent>.json` in the same way. Without it the page behaves as it does from disk.

Apart from the state and the progress, everything on the page is as of the build, and the second line says so. A read that fails changes nothing on the page.

#### The page in the source

The page is kept in `core/site/` as several files, each under the cap on lines: `index.html` is the shell, `styles.css` the styles, and `base.js`, `schematic.js`, `detail.js`, `board.js`, `progress.js`, `now.js`, `sections.js` and `main.js` the script in parts. The rule in `core/src/site/dune` compiles them all into `p8b`, and the stage sets each part inside the shell, so what is written is still one file and the executable needs no file beside it. A new part is one line in the shell and two in that rule.

The fields of the data:

| field | what it holds |
|---|---|
| `format`, `generated`, `commit` | the version of this shape, the UTC time of writing and the commit the site was built from |
| `project` | name, package, about, status and tiers from the schematic |
| `modules` | each module with layer, tier and prefix, and with its card, status and owner, its live clause ids, its recorded test runs, its tests and its fault score |
| `arrows` | each allowed dependency as `from` and `to` |
| `cards` | every card on the board: the cards the schematic draws, then each card opened on the board that it does not draw. Each card with its box, its `surface` as module names, its status and owner from the board, when it was claimed and closed, its commits, and `progress`: the last progress recorded for it (time, agent, step, of, note), or `null` |
| `agents` | each agent with commits on the trunk, claims, closed cards, test runs and when it was last seen on the board |
| `events` | the board's event log counted by kind, and every recorded test run |
| `clauses` | live clauses grouped by prefix with the module that owns each prefix, superseded clauses, and acceptance stories |
| `settings` | `.p8/config.json` as read |
| `build.stages` | the stages that ran before `site` in this build, with result, seconds, role and summary. Empty when `p8b site` runs alone |
| `trunk` | every recorded build of the trunk, the totals `merges` and `breaks`, and `last`, what this build found |
| `signal` | what the page needs to follow progress: `branch` (`p8-now`), `project`, the folder on that branch, and `agents`, those with a file there when the site was built. The page asks for no other file |
| `state` | where the page reads the live state: `branch` (`p8-board`), `project`, the folder on that branch, and `written`, whether `state.json` was there when the site was built. The page asks for it only then |
| `faults` | the latest fault results: planted and caught for each module, the faults no test caught and the tests that catch nothing of their own. `null` until `p8b faults` has run |

The faults stage keeps its latest answer in `<git dir>/p8/facts/<project>.faults.json`. That file is what the site reads, so a build that skips the faults stage still shows the last results.

To serve the site, copy the folder to any static host. Nothing in it depends on GitHub: on another host, live progress is turned on with `?signal=`. A team that wants it on GitHub Pages adds two steps to its own workflow after the build: `actions/upload-pages-artifact` with `path: <project>/.p8/site`, and `actions/deploy-pages` in a job with `pages: write` and `id-token: write`. This repository's workflow does not deploy it. It uploads the folder as a build artifact with the book and the facts.

## The one build of the trunk

Tests never run on a pull request or a branch (ADR 0005). The trunk is built once, centrally, and one build covers every merge since the last trunk that built clean. Three things in plain Git carry this:

- The branch `p8-good` points at the last trunk whose gates passed.
- The branch `p8-builds` holds one commit for each build of the trunk, with the build as one line of JSON in the commit body: the commit built, the merges it covered, whether it broke and, if it did, the first bad commit with its card and agent. It is read the same way as the board.
- The `trunk` stage of `p8b build` counts the commits since `p8-good`. Those are the merges this build covers. When a gate has failed it traces the break.

The trace is Git bisect between `p8-good` and the head, in a spare worktree, so no file of the working directory is touched. At each step bisect runs `p8b gate` on the checkout: the same executable and the same gating stages as the build. The first bad commit is reported in the stage table and the job summary with its `Card:` and `Agent:` trailers:

    test    FAIL    0.54s  gates    20 passed, 8 failed, 0 skipped
    trunk   PASS    2.65s  reports  5 merges since p8-good, broken by b9b98508 stock: refuse a reservation smaller than what is available. Card: stock. Agent: Bram

The stage says so and skips the trace when there is no `p8-good` yet, when `p8-good` is not an ancestor of the head, and when the gates pass on a clean checkout of the head, which means the break is in files that are not committed.

The bisect is done in the core, not by `tools/p8.py find-break` through the pack. Bisect, worktrees and trailers are Git, and Git is the core's own ground. A step of the bisect must run the same gates as the build, which is `p8b gate`. `find-break` runs pytest alone, so a break in the contract checks would go untraced, and every other language would need its own copy.

`p8b mark` records the last build of this checkout: it adds the commit on `p8-builds` and, when the build was clean, moves `p8-good` to the built commit. It pushes nothing. Only the central build runs it, through `core/ci/publish.sh`, which also pushes the two branches. A developer's passing build does not say the trunk is good.

Merges per break is read off the records. `p8b db` writes one `trunk_build` fact for each commit on `p8-builds`, and the site data holds them under `trunk` with the totals `merges` and `breaks` and with `last`, what this build found.

What the trace cannot see: the builder is held still while the project's history is searched. A break caused by a change to `core/` or `tools/` is reported against the project commit where the gates first fail, or not found.

## Local and runner are one process

`.github/workflows/p8-build.yml` runs on every push to main that changes more than text, and by hand. It never runs for a pull request. One build runs at a time and at most one waits, always the newest. The runner does this, in order:

1. Checks out `main` as it stands when the job starts, with its whole history.
2. Runs `core/ci/setup.sh`, the script a developer runs. It installs OCaml, dune and pytest from the system's package manager when they are missing, builds `p8b`, runs the core's tests, makes sure the `p8-board` branch exists locally, and puts `p8b` on the path. No compiler is built on the runner.
3. Runs `p8b build` in `examples/shop` with `P8_OFFLINE=1`. This is the command a developer runs.
4. Runs `core/ci/publish.sh`, also when the build failed: `p8b mark`, then a push of `p8-builds` and `p8-good`.
5. Uploads the book, the facts and the site as build artifacts.

What differs from a local run is installation and step 4. The stage table is printed in the job log because `p8b` prints it everywhere. It also appears in the job summary because `p8b` appends the same table as Markdown to the file named by `GITHUB_STEP_SUMMARY` whenever that variable is set. Set it on a laptop and the same file is written.

Verified on a laptop, in a temporary repository with a bare repository as its origin: a clean build moves `p8-good` and pushes it, a trunk with one breaking commit among harmless ones is traced to that commit with its card and agent, the record lands on `p8-builds`, and the next build reads it into the facts and the site. First exercised on GitHub: the push trigger with its ignored paths, the concurrency group, the checkout of `main`, the push of the two branches with the runner's token, and the artifact upload.

## Layout

    core/
      bin/main.ml         the executable
      src/                the library. Each module is a folder holding its .ml and its .mli
        jx/               small JSON readers
        proc/             run a command, read and write files
        schematic/        .p8/schematic.json and .p8/config.json
        clause/           clause lines and supersession (pure)
        git/              the trunk's commits and the board's events
        pack/             find a language pack and call it
        stage/            what a stage is, how it is timed and printed
        project/          one project on disk
        registry/         where stages announce themselves: build order, commands and options are read from it
        stages/           what stages share: asking the pack, keeping a result
        contract/         the rules of the check, judged from facts a pack reports (pure but for one call)
        decisions/        decision blocks in commit messages, and which project a clause belongs to (pure)
        check/            the check stage
        test/             the test stage
        faults/           test redundancy from planted faults (pure), and the faults stage
        trunk/            merges since the last clean trunk, the trace of a break, the record of a build, and the trunk stage
        book/             the chapters (pure), writing them, and the book stage
        db/               the facts (pure), writing them, and the db stage
        site/             the data of the site (pure), writing it, the site stage, and the rule that compiles the page in
        cli/              arguments read against the registry, build, job summary
      test/               one folder for each module that has tests, each with its own dune file
        support/          what the test programs share. It holds no test
      site/               the page of the site: index.html, the shell, and its parts
      packs/python/       the Python pack
      ci/setup.sh         make a machine ready
      ci/publish.sh       after the central build: record it and push p8-builds and p8-good
      PROTOCOL.md         the pack protocol

The folders under `src/` are not namespaces. `src/dune` says `(include_subdirs unqualified)`, so a module keeps its plain name wherever its folder is, and `Book` is still `Book`. A folder is there so that the schematic can give a module its files by naming one folder, with no file listed one by one.

## Real and stub

Real, in OCaml:

- Finding the project, reading the schematic and the settings, refusing a schematic whose arrows or cards name a module that is not drawn.
- Reading clauses from `git log` with supersession. The rules match `tools/p8.py`.
- Reading board events from the `p8-board` branch. The core only reads the board. The branches it writes are `p8-builds` and `p8-good`, and only through `p8b mark`. It uses the local branch, or `origin/p8-board` when there is no local one.
- `book`, `db`, `site` and `trunk`, with the trace by bisect.
- Running stages, timing them, gating, the exit code and the job summary.
- The check. The pack reports plain facts about the code through its `facts` verb: each source file with its imports, each test file with its count of tests and each text file with its count of lines, over the files the tool's own check judges, and each function. `Contract` judges them against the schematic and the settings, so the arrow rule, the interface rule and the caps are written once for every language. The caps it judges, with what holds when a project sets nothing: six gating tests for a module, counted over every tracked test file in its homes (`testing.cap_per_surface`); 300 lines for any tracked text file, source or not, except the kinds `json` and `lock` (`quality.max_file_lines`, `quality.uncapped_kinds`); 40 lines and 10 branches for a function (`quality.max_function_lines`, `quality.max_branches`); typed parameters and returns (`quality.typed`). Facts that lack one of the four lists are refused, never judged as empty. `p8b check` writes nothing to the board. `core/test/contract/equivalence.sh` compares its verdict with `tools/p8.py check`.
- The redundancy report from planted faults.

Thin, to be replaced:

- The Python pack hands `test` to pytest and `faults` to `tools/plant_faults.py`.
- The pack still answers the retired `check` verb. No stage calls it any more.
- There is no linter in the `test` stage.
- The pack is found beside the executable. There is no installed layout yet.

Not here:

- Board writes of any kind: claims, commits, sync. They stay in `tools/p8.py`.
- Test timings in the facts come from board events only. `p8b test` does not record its own run.
