# Commits are specs, and pull requests are ADRs

A commit says what the system must now do. A pull request records a decision that shapes the system. A reviewer reads the decision and the specs under it, and does not need the diff to follow it.

## Commits

```
<module>: <what is now true, in one line>

<Two or three sentences on the behaviour, for a reader who has not seen the diff.>
```

- Good: `stock: a reservation never exceeds what is available`. Bad: `fix reserve bug`, `update _impl`, `wip`.
- A clause is one statement of how something must behave, with an id such as `STK-2`. The commit that makes it true introduces it with a line `Clause: STK-2: text`; a later commit retires it with `Supersedes: STK-2`. What a module promises to others is introduced with its interface.
- An implementation commit names the clauses it satisfies with `--clauses "STK-1, STK-2"`. A rule of the module that must hold from now on becomes a new clause, with a test that names it. It never changes what the interface already promises. `p8 commit` adds the `Card:` and `Agent:` lines.

## When one is needed

Read the setting `delivery.pull_requests` with `p8 settings`.

**true** (the default)

- Nothing is pushed to main on origin. The pre-push hook refuses it.
- Work is committed in the workspace as usual and delivered with `p8 pr <name> --title "ADR: <the decision>" --body <file>`. That pushes a branch and prints the link to open the pull request.
- Every pull request is an ADR. For work that stays inside one box and keeps its contract the ADR is short. For a change to an interface, to the schematic or to a clause it is full.
- It lands by rebase, which keeps one line of history and every spec commit. Never squash. A squash destroys the clauses.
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

## Where a decision lives

Git is the only record: no ADR files, no `adr/` folder and no document that restates what Git holds. `p8 pr` puts the description, written to a scratch file outside the repository and passed with `--body`, into the message of the last commit of the pull request, as a block that starts with `Decision:`, and the same text is the pull request's description on the host.
