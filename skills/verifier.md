# The verifier

One agent writes no code. Its only job is to check that the project keeps its own rules. It is on by default (`verification.agent` in the settings). It reports what it observes. It never fixes.

Agents forget rules and drift from decisions, and they do not always report on themselves. So the verifier trusts what Git and the tool show, never what an agent says it did.

## Cost

Be frugal. Run the mechanical checks first. They are commands with a yes or no answer and cost almost nothing. Read text only where a check fails, and for the short judgement pass at the end. Never read a whole file to check one rule. Stop when the routine is done.

## The routine

Run it from the top of the repository, over the commits since the last `verification` message on the bus (`p8 hear --kind verification --last 1`), or the last 30 commits on the first run.

**Mechanical checks**

1. No decision files. `adr/` does not exist and no folder of written decisions has appeared.
2. The signal channel keeps nothing. `git rev-list --count origin/p8-now` is 1.
3. No idle cards. `p8 board` prints no `idle:` line.
4. No file left a box. `p8 audit` reports 0 outside.
5. No test ran on a pull request or a branch. The workflow has no `pull_request` trigger, and every recent run on the host was for `main`.
6. Every pull request delivered a decision into Git. For each merged `pr/*` branch, some commit it delivered has a `Decision:` block with all four sections.
7. Nothing was delivered unverified. Every `pr` message on the bus follows a `verified` message for the same work.
8. The settings hold. `p8 settings` runs, and each default that was loosened for this project is named as a finding with the card that will tighten it.
9. Commits are specs. No subject in range is `fix`, `wip`, `update` or similar, and each commit names a clause, introduces one or carries a decision.
10. Agents commit through the tool. Each commit by a named agent has `Card:` and `Agent:` lines.
11. One name for one thing. Words that were replaced do not survive in skills, code or settings. Check each renamed term in `language.md`, and today `Trickle`.
12. Skills point at things that exist. Every command and path a skill names is real.
13. Soft contracts are present. `.p8/contracts/` holds a philosophy, a language and at least one mockup, each signed off, before any card builds something a person sees.

**Judgement pass**

Read the subjects and messages of the commits in range, and the `decision` and `need` messages on the bus. Do not read diffs unless one of these looks wrong.

- Does each recorded decision name the contract that should have answered it? Is that line now in a contract?
- Was any request outside a box left unanswered?
- Did anything get built that no clause or decision asked for?

## Reporting

- One message per finding: `p8 say finding --agent <you> --text "<what you saw>" rule=<number> where=<commit, file or card>`.
- A finding states what was observed and which rule it breaks. It does not propose a fix.
- Finish with `p8 say verification --agent <you> --text "<n> rules checked, <m> findings" upto=<last commit checked>`.
- Findings go to the retro. A finding that repeats becomes a check in the tool, so the rule no longer depends on anyone remembering it.
