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
