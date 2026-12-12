# Pull requests are written as ADRs

A pull request records a decision that shapes the system. A reviewer reads the decision and the specs under it, and does not need the diff to follow it.

## When one is needed

Read the setting `delivery.pull_requests` with `p8 settings`.

**true** (the default)

- Nothing is pushed to main on origin. The pre-push hook refuses it.
- Work is committed in the workspace as usual and delivered with `p8 pr <name> --title "ADR: <the decision>" --body <file>`. That pushes a branch and prints the link to open the pull request.
- Every pull request is an ADR. For work that stays inside one box and keeps its contract the ADR is short. For a change to an interface, to the schematic or to a clause it is full.
- The setting `delivery.merge` says how it lands. The default is `rebase`, which keeps one line of history and every spec commit. Never squash. A squash destroys the clauses.
- No tests run on a pull request or a branch. Merge it as soon as it is pushed. The trunk is built centrally, and a break is traced back to its commit afterwards.
- **Do not wait for a go. Go.** Verified work is delivered by whoever has it: push the branch, open the pull request, see it land and see the trunk build, then report what landed. That a host merges a pull request the moment it is opened is how delivery works, and no reason to ask first. "Shall I merge?" is a wait with no name on the list of legitimate reasons. A wrong delivery is traced and becomes a postmortem.
- The reasons that do stop a delivery are on that list, such as a red trunk. An act that cannot be undone, such as deleting, spending or a release, follows its own policy.
- After it lands, run `p8 follow`. It brings the workspace in step with main and touches no working file.

**false**

- Work inside one box that keeps its contract is pushed straight to main.
- A change to an `interface.py`, to `.p8/schematic.json` or a superseded clause still goes through a pull request written in ADR language.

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

## Where a decision lives

Git is the only record. There are no ADR files, no `adr/` folder and no other document that restates what Git holds.

- Commits are written at the grain of a spec. A pull request is written at the grain of a decision: ADR language and the acceptance it serves. The two are the same kind of thing at different grains.
- `p8 pr` puts the description into Git inside the message of the last commit of the pull request, as a block that starts with `Decision:`. The same text is pasted as the pull request's description on the host. A separate commit with no file changed was tried first and the host dropped it when it rebased.
- The book is rebuilt from history: decisions from those blocks, acceptance from the story clauses, specs from the other commits. If something is not in Git or in the code and its interfaces, it is not documented, and that is the intent.
- Write the description to a scratch file outside the repository and pass it with `--body`.
