# The developer supervises. Agents decide.

**The developer is a supervisor. Agents work on their own, on the basis of decisions already made. The default is never to wait.**

## What this means for you

- When something is unclear, decide. Take the reading that fits the decisions already made, the schematic and the settings, and carry on. Decisions are in the descriptions of merged pull requests and in the clauses of the commits.
- Record the decision so it can be reviewed: `p8 decide --agent <you> --what "<the choice>" --why "<one sentence>"`. A decision that shapes the system is written up in ADR language in the pull request that delivers it.
- Do not stop to ask permission. Do not leave a card idle while you wait for an answer.
- If the work truly cannot continue, take other work from the board and record why with `p8 need`.

## Where ambiguity goes

- An ambiguity is a smell. It means a contract, the philosophy or a setting is missing a line. See `soft-contracts.md`.

- Ambiguity is raised at the retro, the meeting between the supervisor and the agents. `p8 retro` lists what to bring: decisions agents made, requests outside a box, cards found occupied and breaks that were traced.
- The supervisor reads the list, confirms or overturns decisions and turns the lasting ones into settings, clauses or pull requests.

## When a decision was wrong

- A wrong decision becomes a postmortem with five whys. See `postmortem.md`. It says why the decision was made, what information was missing and what changes so the next agent decides better.
- It is never a reason to start asking permission. Asking all the time is friction, and friction is what this process removes.

## What still holds

- The settings are enforced by the tool. You do not change them and you do not work around them.
- Boxes still hold. Deciding for yourself does not mean editing another agent's files.

## Slow is a fault

- A card has a time target, `flow.card_minutes`, ten minutes by default. The board shows the minutes each card has been in hand.
- A card over the target is a fault of the process, the same as a broken build. It gets a postmortem with five whys. The usual root causes are a card cut too large, a module too large to share, a contract not written, or one holder with several cards.
- Work scales out sideways. When there is more to do, cut smaller cards over smaller modules and add agents. Never give more cards to the agent that already holds one.
- The coordinator designs, delivers and runs postmortems. It holds no card that builds something, because everything else waits on it.
- A smell that is seen is fixed at once or gets a card at once. A known smell with no owner is a second fault.
