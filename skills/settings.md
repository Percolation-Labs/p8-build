# Settings

The process is not one fixed way of working. A team chooses some things. Those choices are settings in `.p8/config.json`. Skills tell you to read a setting and act on its value. The tool enforces the value, so a setting is never only advice.

Run `p8 settings` before you start. It prints every setting, its value, what it means and what enforces it.

## The settings

- `delivery.pull_requests`, default `true`. Work reaches main on origin only through a pull request written as an ADR. When `false`, work is pushed straight to main.
- `delivery.merge`, default `rebase`. The other value is `merge`. Squashing is never allowed.
- `testing.mode`, default `after-interfaces`. See `testing.md`. The other value is `as-you-go`. A contract and a gating test belong to their module: the holder of a card on that module may change them, and nobody else.
- `testing.cap_per_surface`, default `6`.
- `testing.local_budget_secs`, default `60`. The project's tests must run locally inside it.
- `testing.story_budget_secs`, default `20`. The most processor seconds one test file may cost in a clean copy. Every commit pays for each story it owes, so the commit that makes a story slow fails and is told which.
- `verify.commands`, default `["python3 -B -m pytest -q -p no:cacheprovider tests"]`, the Python tests. What verification runs, each command in a clean copy of the committed work.
- `verify.mode`, default `surface`. What a commit and a delivery spend before the trunk build, which runs everything. `strict`: every command of `verify.commands`. `surface`: a commit runs the tests of the modules it touched, a delivery those and the tests of the modules one arrow away that use them, and a test that passed on the same content is not run again. `lucky`: a commit runs only the check, a delivery its own modules' tests.
- `watchdog.escapes`, default `2`; `watchdog.window_hours`, default `24`; `watchdog.red_minutes`, default `60`. An escape is a trunk break traced to a commit verified under `surface` or `lucky`. That many escapes in the window, or a trunk red past its minutes, put `verify.mode` one step stricter by itself until `p8 set` sets it again.
- `verify.on_commit`, default `true`. `p8 commit` checks every commit from a clean copy and takes it back if that fails.
- `edit.in_place`, default `refuse`. A commit takes only files that were put with `p8 put`. The other value is `flag`: a file changed in the shared folder is a fault line on the board and its holder's commit takes it anyway.
- `quality.typed`, default `true`; `quality.max_function_lines`, default `40`; `quality.max_branches`, default `10`. See `code-quality.md`.
- `quality.max_file_lines`, default `300`. The longest any text file may be.
- `quality.uncapped_kinds`, default `["json", "lock"]`. The kinds of file that cap leaves out, from a closed list.
- `verification.agent`, default `true`. See `verifier.md`. When `false`, no verifier is started.
- `flow.agents`, default the number of processors. How many agents may work at once, read from the machine when the project is made.
- `flow.card_minutes`, default `10`. How long a card may stay in hand and a need may wait. `p8 board` prints a fault line past it.
- `flow.quiet_minutes`, default `10`. How long an agent may give no sign on its card before it counts as stopped: its file and contract leases free for the next agent that asks, and its put files stay kept under its card. The time a machine sleeps does not count among the agents on it; an agent on another machine cannot see the sleep, so there it does. A step declared with `p8 progress --minutes` holds them longer, up to `flow.step_cap_minutes` (100).
- `flow.max_open_cards`, default `20`; `flow.max_open_needs`, default `30`. How many cards may be open with no agent, and how many needs may wait untaken. At either cap `p8 cut` refuses a new card and names the batch to deal with first. `p8 take` is never refused for it.
- `process.max_rules`, default `25`; `process.max_skills`, default `12`; `process.max_skill_lines`, default `60`; `process.max_philosophy_lines`, default `100`. The caps on the process itself.

## Rules

- The defaults above are the ones a new project starts with. A story compares each with the file `p8 init` writes, so change a default here and in the tool together.
- `p8 set` writes `.p8/config.json` the way every other change is written: it is put, so the project's own refusal of an edit made in place never stops a settings card.
- The tool's settings module is the one reader of `.p8/config.json`. Code asks it for a value and gets the default when the file is silent. Nothing else reads the file.
- A setting is a decision, so it is changed the way every decision is made: never wait. When a choice is unclear and a team could differ on it, take the sensible default with `p8 set <key> <value>`, commit the file with the reasoning and the evidence in the message, and flag that it was unclear so the daily review settles it. A setting the supervisor has already decided is theirs, and an agent that disagrees with one records a need rather than changing it.
- If a setting stops you from doing something, do not work around it. Report it.
- If a skill and a setting disagree, the setting wins.
- A new choice that teams will differ on becomes a setting with a default. It does not become a second skill.

## Caps

A cap is a limit with a number. When something reaches its cap, nothing more is added until something is judged and pruned. That is the purpose of a cap. It forces the question of what is worth keeping.

- Every cap is a setting, so a team can move it. Moving a cap is a decision and is recorded as one.
- Every cap names its measure, the thing that decides what is pruned. Tests per surface are pruned by which planted faults each test catches. A file over its lines is split along its modules. A card over its minutes gets a postmortem. A board at its cap is pruned by the module with the most open.
- The caps today are tests per surface, seconds for the local tests, lines per function, branches per function, lines per file, minutes per card, and the open cards and open needs of the board.
- The process is capped the same way: `process.max_rules`, `process.max_skills`, `process.max_skill_lines` and `process.max_philosophy_lines`. A new rule at the cap replaces a weaker one or merges with one. The measure is whether the rule has ever caught anything.
- Keep a few strong ideas. A rule written for one case is brittle. Fix the idea it should have followed from.
- A cap can be wrong. When a cap forces worse work, say so with `p8 need`. Do not work around it.
