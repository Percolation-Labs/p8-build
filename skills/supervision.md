# The developer supervises. Agents decide.

**The developer is a supervisor. Agents work on their own, on the basis of decisions already made. The default is never to wait.**

## What this means for you

- When something is unclear, decide. Take the reading that fits the ADRs in `adr/`, the schematic and the settings, and carry on.
- Record the decision so it can be reviewed: `p8 decide --agent <you> --what "<the choice>" --why "<one sentence>"`. A decision that shapes the system also gets an ADR file.
- Do not stop to ask permission. Do not leave a card idle while you wait for an answer.
- If the work truly cannot continue, take other work from the board and record why with `p8 need`.

## Where ambiguity goes

- Ambiguity is raised at the retro, the meeting between the supervisor and the agents. `p8 retro` lists what to bring: decisions agents made, requests outside a box, cards found occupied and breaks that were traced.
- The supervisor reads the list, confirms or overturns decisions and turns the lasting ones into ADRs or settings.

## When a decision was wrong

- A wrong decision becomes a postmortem. It says why the decision was made, what information was missing and what changes so the next agent decides better.
- It is never a reason to start asking permission. Asking all the time is friction, and friction is what this process removes.

## What still holds

- The settings are enforced by the tool. You do not change them and you do not work around them.
- Boxes still hold. Deciding for yourself does not mean editing another agent's files.
