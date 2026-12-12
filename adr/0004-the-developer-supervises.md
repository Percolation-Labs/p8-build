# ADR: The developer supervises and agents never wait by default

## Context

A process in which agents stop for permission is slow in the same way a merge queue is slow. The work waits on one person. The first pull request showed it. It sat open because the agent expected the developer to press the button.

## Decision

The developer is a supervisor. Agents work on their own, on the basis of decisions already made: the ADRs, the schematic and the settings. The default is never to wait.

- An agent that meets something unclear decides, records the decision with `p8 decide` and carries on.
- Ambiguity is raised at the retro, the meeting between the supervisor and the agents. `p8 retro` lists what to bring.
- A decision that turns out wrong becomes a postmortem. It does not become a reason to ask permission next time.
- Agents open and merge their own pull requests. Nothing waits on a build (ADR 0005).

## Consequences

- Some decisions will be wrong and will reach main before the supervisor sees them. That is accepted. The retro and the postmortem are where the system learns, the same way it learns from a boundary that leaked.
- The supervisor's attention goes to decisions and retros and no longer to approvals.
- Settings and boxes stay enforced by the tool, so autonomy has edges that do not depend on an agent's judgement.
- What the supervisor must still sign off is deliberately left open. The schematic is the likely candidate and it is not decided here.

## Alternatives rejected

- Approval before every merge. It puts the queue back with one person at its head.
- Asking whenever unsure. Agents are unsure often, so the supervisor would spend the day answering.
