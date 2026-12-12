# Pull requests are written as ADRs

A pull request records a decision that shapes the system. A reviewer reads the decision and the specs under it, and does not need the diff to follow it.

## When one is needed

- Any change to an `interface.py`.
- Any change to `.p8/schematic.json`: a new box, a new arrow, a removed arrow.
- Any clause that is superseded.

A change that stays inside one box and keeps its contract needs no ADR. It goes straight to trunk.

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

In this v0 there is no hosted pull request. An ADR is a file in `adr/` committed by the design stage.
