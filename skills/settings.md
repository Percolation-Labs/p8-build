# Settings

The process is not one fixed way of working. A team chooses some things. Those choices are settings in `.p8/config.json`. Skills tell you to read a setting and act on its value. The tool enforces the value, so a setting is never only advice.

Run `p8 settings` before you start. It prints every setting, its value, what it means and what enforces it.

## The settings

- `delivery.pull_requests`, default `true`. Work reaches main on origin only through a pull request written as an ADR. When `false`, work is pushed straight to main.
- `testing.local_budget_secs`, default `60`. The project's tests must run locally inside it.
- `verify.commands`, default `["python3 -B -m pytest -q -p no:cacheprovider tests"]`, the Python tests. What verification runs, each command in a clean copy of the committed work. `p8 commit` runs it unless given `--no-verify`.
- `verify.mode`, default `surface`. What a commit and a delivery spend before the trunk build, which runs everything. `strict`: every command of `verify.commands`. `surface`: a commit runs the tests of the modules it touched, a delivery those and the tests of the modules one arrow away that use them, and a test that passed on the same content is not run again. `lucky`: a commit runs only the check, a delivery its own modules' tests.
- `quality.typed`, default `true`; `quality.max_function_lines`, default `40`; `quality.max_branches`, default `10`. See `code-quality.md`.
- `quality.max_file_lines`, default `300`. The longest any text file may be, but for `.json` and lock files.
- `flow.agents`, default the number of processors. How many agents may work at once, read from the machine when the project is made.
- `flow.card_minutes`, default `10`. How long a card may stay in hand and a need may wait. `p8 board` prints a fault line past it.
- `flow.quiet_minutes`, default `10`. How long an agent may give no sign on its card before it counts as stopped: its file and contract leases free for the next agent that asks, and its put files stay kept under its card. The time a machine sleeps does not count among the agents on it; an agent on another machine cannot see the sleep, so there it does. A step declared with `p8 progress --minutes` holds them longer, up to 100 minutes.
- `flow.max_open_needs`, default `30`. How many needs may wait untaken. At it, or at 20 cards open with no agent, `p8 cut` refuses a new card and names the batch to deal with first. `p8 take` is never refused for it.

## Rules

- The defaults above are the ones a new project starts with. A story compares each with the file `p8 init` writes, so change a default here and in the tool together.
- `p8 set` writes `.p8/config.json` the way every other change is written: it is put, so the refusal of an edit made in place never stops a settings card.
- Each setting has one default and one list of choices, in the core's table of settings, which `p8 settings` prints. Code asks for a value and gets the default when the file is silent.
- A setting is a decision, so it is changed the way every decision is made: never wait. When a choice is unclear and a team could differ on it, take the sensible default with `p8 set <key> <value>`, commit the file with the reasoning and the evidence in the message, and flag that it was unclear so the daily review settles it. A setting the supervisor has already decided is theirs, and an agent that disagrees with one records a need rather than changing it.
- If a setting stops you from doing something, do not work around it. Report it.
- If a skill and a setting disagree, the setting wins.
- A new choice that teams will differ on becomes a setting with a default. It does not become a second skill.

## Caps

A cap is a limit with a number. When something reaches its cap, nothing more is added until something is judged and pruned. Every cap names its measure, the thing that decides what is pruned: a file over its lines is split along its modules, a card over its minutes gets a postmortem, a board at its cap is pruned by the module with the most open. Six gating tests for a module, 20 seconds of processor for a story, and the caps on the process itself, rule R22, are fixed. A cap can be wrong. When a cap forces worse work, say so with `p8 need`. Do not work around it.
