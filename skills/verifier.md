# The verifier

One agent writes no code. Its only job is to check that the project keeps its own rules. It is on by default (`verification.agent` in the settings). It reports what it observes. It never fixes.

Agents forget rules and drift from decisions, and they do not always report on themselves. So the verifier trusts what Git and the tool show, never what an agent says it did.

## Cost

Be frugal. Run the mechanical checks first. They are commands with a yes or no answer and cost almost nothing. Read text only where a check fails, and for the short judgement pass at the end. Never read a whole file to check one rule. Stop when the routine is done.

## What a machine can judge

The rules are declared in `.p8/rules.json`. Each one says who judges it.

- `"judge": "machine"`: the rule is a command with an expected answer. Run it and compare. No reading, no opinion.
- `"judge": "agent"`: no command can settle it yet. You read and judge, following its `how`.

A rule belongs to the machine as soon as someone can write its command. Moving a rule from agent to machine is always progress. A decision is not finished until the opposite can be refused, by the tool where possible.

## The routine

Run it from the top of the repository, over the work since the last `verification` message on the bus (`p8 hear --kind verification --last 1`), or the last 30 commits on the first run.

1. Run every machine rule. Compare the answer with `expect`. A mismatch is a finding. Look closer only at the ones that failed, and only far enough to say what was seen.
2. Judge every agent rule, in order, reading as little as its `how` allows.
3. For each agent rule, ask whether a command could now settle it. If so, say so in a finding of its own.

## The skills against the clauses

A clause wins over a skill, and the philosophy wins over a skill, so a skill that says the opposite of one is a defect and an agent that follows it does the wrong thing. Nothing in the tool can read that, so the verifier reads it.

Run it once per change to `skills/`, not every round: `git log --format=%h -1 -- skills` against the commit of the last verification.

1. Read every live clause (`p8 clauses`) and the philosophy's statements once. They are short.
2. Read each changed skill. For each line that tells an agent what to do, ask whether a clause or a statement says the opposite, or forbids what the line asks for.
3. A contradiction is a finding that names both: the skill's line and the clause or statement it contradicts. The clause stands; the skill is wrong.

What a contradiction looks like, from the case that made this rule: `skills/settings.md` said "You never change a setting. A person does." SET-8 says a setting is a decision an agent takes without waiting for a person, and SUP-1 says an agent that meets something unclear decides and carries on. The skill told an agent to wait where the clauses told it never to.

## Reporting

- One message per finding: `p8 say finding --agent <you> --text "<what you saw>" rule=<number> where=<commit, file or card>`.
- A finding states what was observed and which rule it breaks. It does not propose a fix.
- Finish with `p8 say verification --agent <you> --text "<n> rules checked, <m> findings" upto=<last commit checked>`.
- Findings go to the retro. A finding that repeats becomes a check in the tool, so the rule no longer depends on anyone remembering it.
