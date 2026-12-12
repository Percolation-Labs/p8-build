# Settings

The process is not one fixed way of working. A team chooses some things. Those choices are settings in `.p8/config.json`. Skills tell you to read a setting and act on its value. The tool enforces the value, so a setting is never only advice.

Run `p8 settings` before you start. It prints every setting, its value, what it means and what enforces it.

## The settings

- `delivery.pull_requests`, default `true`. Work reaches main on origin only through a pull request written as an ADR. When `false`, work is pushed straight to main.
- `delivery.merge`, default `rebase`. The other value is `merge`. Squashing is never allowed.
- `testing.mode`, default `after-interfaces`. See `testing.md`. The other value is `as-you-go`.
- `testing.cap_per_surface`, default `6`.
- `testing.local_budget_secs`, default `60`. The project's tests must run locally inside it.
- `quality.typed`, `quality.max_function_lines`, `quality.max_branches`. See `code-quality.md`.

## Rules

- You never change a setting. A person does, with `p8 set <key> <value>`, and commits the file.
- If a setting stops you from doing something, do not work around it. Report it.
- If a skill and a setting disagree, the setting wins.
- A new choice that teams will differ on becomes a setting with a default. It does not become a second skill.

## Caps

A cap is a limit with a number. When something reaches its cap, nothing more is added until something is judged and pruned. That is the purpose of a cap. It forces the question of what is worth keeping.

- Every cap is a setting, so a team can move it. Moving a cap is a decision and is recorded as one.
- Every cap names its measure, the thing that decides what is pruned. Tests per surface are pruned by which planted faults each test catches. A file over its lines is split along its modules. A card over its minutes gets a postmortem.
- The caps today are tests per surface, seconds for the local tests, lines per function, branches per function, lines per file and minutes per card.
- The process is capped the same way: `process.max_rules`, `process.max_skills` and `process.max_skill_lines`. A new rule at the cap replaces a weaker one or merges with one. The measure is whether the rule has ever caught anything.
- Keep a few strong ideas. A rule written for one case is brittle. Fix the idea it should have followed from.
- A cap can be wrong. When a cap forces worse work, say so with `p8 need`. Do not work around it.
