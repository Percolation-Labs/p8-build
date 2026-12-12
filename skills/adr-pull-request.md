# Pull requests are written as ADRs

A pull request records a decision that shapes the system. A reviewer reads the decision and the specs under it, and does not need the diff to follow it.

## When one is needed

Read the setting `delivery.pull_requests` with `p8 settings`.

**true** (the default)

- Nothing is pushed to main on origin. The pre-push hook refuses it.
- Work is committed in the workspace as usual and delivered with `p8 pr <name> --title "ADR: <the decision>" --adr <file>`. That pushes a branch and prints the link to open the pull request.
- Every pull request is an ADR. For work that stays inside one box and keeps its contract the ADR is short. For a change to an interface, to the schematic or to a clause it is full.
- The setting `delivery.merge` says how it lands. The default is `rebase`, which keeps one line of history and every spec commit. Never squash. A squash destroys the clauses.
- No tests run on a pull request or a branch. Merge it as soon as it is pushed. The trunk is built centrally, and a break is traced back to its commit afterwards.
- After it lands, run `p8 follow`. It brings the workspace in step with main and touches no working file.

**false**

- Work inside one box that keeps its contract is pushed straight to main.
- A change to an `interface.py`, to `.p8/schematic.json` or a superseded clause still gets an ADR, as a file in `adr/`.

## Shape

```
# ADR: <the decision, as a statement>

## Context
What forced the decision.

## Decision
What changes in the schematic or the contract.

## Consequences
Which boxes are affected and which clauses are added or superseded.

## Alternatives rejected
What else was considered and why it lost.
```

`p8 pr` refuses a title that does not start with `ADR: ` and a body with any of the four sections missing or empty.

## The record

- Every ADR is also a file in `adr/`, numbered in order, committed with the change it decides. The pull request body is that file.
- A decision that changes no code still gets an ADR file and a pull request. Decisions are part of the history the book is built from.
