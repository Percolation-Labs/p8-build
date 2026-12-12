# Postmortems and five whys

When something goes wrong we find out why, all the way down. We do not paste a fix over the place it showed up. A fix that only removes the symptom is overfitting. The same fault will come back somewhere else.

## When one is owed

- A build of the trunk fails.
- A commit does not build from a clean copy.
- The verifier publishes a finding.
- An agent's decision turns out wrong.
- A boundary leaks: work needed something outside its surface.
- A bare result that surprises you, including a result of nothing.

Whoever caused it writes the postmortem. If nobody can tell who caused it, whoever found it does.

## Five whys

Ask why, and ask why of the answer, five times or until you reach something in the list below. Each answer is a fact you checked, never a guess. If you cannot check it, say so and go and find out.

Stop only when the cause is one of these, because these are what the system is built from.

- A line missing from a contract, the philosophy or the language.
- A boundary or a home drawn wrong in the schematic.
- A rule that depended on someone remembering it, with no check.
- A setting with the wrong default.
- The order of work was broken: code before contract, contract before schematic.

"The agent made a mistake" is never the last why. Ask what let the mistake through.

## What a postmortem contains

It is the message of the commit that makes the root fix. There is no postmortem document.

1. What happened, as observed.
2. The five whys, numbered.
3. What was missing.
4. What changes at the root, and which rule now checks it. Where a machine can check it, the check is part of the fix.
5. What was done at the symptom, if anything, and that it is not the fix.

Then say it on the bus: `p8 say postmortem --agent <you> --text "<one sentence root cause>" commit=<the fix> card=<card>`.

## Rules

- Never a hot fix alone. A symptom may be patched to unblock others, in the same change as the root fix or with a card for the root fix opened at once.
- A postmortem that ends in "be more careful" is not finished.
- If two postmortems reach the same root cause, the first root fix did not work. Say so.
