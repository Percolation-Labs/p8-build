# ADR: Tests never run on a pull request or a branch. The trunk is built once, centrally

## Context

Today every pull request is rebased and tested before it merges. With agents writing code the number of pull requests rises and the test bill rises with it. The first pull request here was built six times before it merged.

The schematic is a declared hypothesis that boxes are independent. If the hypothesis holds, testing each pull request buys nothing that a build of the trunk would not also show. The experiment is to act on that and find where it breaks.

## Decision

It is never necessary to run tests on a pull request or on a branch. Pull requests merge without a build. The trunk is built centrally, at intervals, and one build covers every merge since the last one.

- A pull request merges as soon as it is pushed. Nothing waits on a runner.
- The build runs on the trunk only. While one build runs, later merges collapse into a single waiting build.
- When a trunk build fails, the tool traces the break to the commit, the card and the agent with bisect, starting from the last trunk that built clean. That becomes a postmortem and counts against the boundary that was predicted independent.
- Local verification is the contributor's responsibility. `p8 verify` runs the schematic check and the project's tests on the contributor's own machine, and it must finish in under a minute (`testing.local_budget_secs`). `p8 pr` refuses work that was not verified. That costs no central build.
- The trunk build exists to find what could not be seen from one box. A break that local verification would have caught is counted separately, as a failure of the contributor and not of the schematic.

## Consequences

- Build cost stops growing with the number of pull requests. A thousand merges between two builds cost one build.
- Main can be broken between builds. That is accepted. The system gets its information from where the hypothesis fails, and the last good trunk is always known.
- How good the system is at predicting independence becomes a number: merges per break, for each boundary.
- This is the hypothesis under test. If breaks come too often to trace cheaply, the fix goes into the schematic and the contracts first, and per-pull-request testing stays out.

## Alternatives rejected

- Test every pull request. It is the queue this project exists to remove.
- Test only the pull requests that touch a contract. It may come back as a refinement if contract changes turn out to be where the breaks are, and it would be a setting.
