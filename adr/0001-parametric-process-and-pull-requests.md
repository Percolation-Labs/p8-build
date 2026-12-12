# ADR: The process is parametric, and main moves only through pull requests by default

## Context

Every change so far went straight to main, so the ADR skill had never been used. One decision of ADR size, moving the board onto a branch, got only a commit message. Teams also differ on how they work. Some want pull requests and some push to trunk. Some write tests as they go and some harden after the interfaces are proven. One fixed process would fit one team.

## Decision

Choices that teams differ on are settings in `.p8/config.json`, each with a default and a closed set of values. Skills read a setting and act on its value. The tool enforces the value, so a setting is never only advice.

- `delivery.pull_requests`, default true. A pre-push hook refuses a push to main on origin. `p8 pr` pushes the work as a branch and refuses a title without `ADR: ` or a body with a missing or empty section.
- `testing.mode`, default after-interfaces. The other value is as-you-go.
- `testing.cap_per_surface` and the three `quality` limits become settings with defaults.
- `p8 settings` prints every setting with its meaning and what enforces it. `p8 set` changes one and refuses a value outside the choices.
- `p8 init` writes the defaults and installs the hook.

## Consequences

- This pull request is the first to follow the rule. From here main on this repository moves only by merge.
- The workspace keeps committing to its local main. Pull requests land by rebase by default (`delivery.merge`). `p8 follow` then moves the workspace onto main and replays any local commits that have not been delivered. A squash is never allowed because it destroys the spec commits.
- The hook lives in `.git/hooks`, so a fresh clone is unguarded until `p8 guard` runs there. Branch protection on GitHub is the server-side half and is not set up yet.
- `testing.mode` is enforced only indirectly, through boxes and the cap. Nothing yet refuses a gating test added too early by the design stage.
- Clauses added: STORY-4, SET-1, SET-2, SET-3.

## Alternatives rejected

- One skill per way of working. The skills would drift apart and nothing would say which one is in force.
- Settings as advice only. An agent can read a rule and still drift. The 25 untyped functions in the shop showed that.
- A branch for each card committed from the shared working directory. Agents share one checkout, so the workspace could not follow main after a merge without touching other agents' unfinished files.
