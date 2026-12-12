# Philosophy of P8 Build

Status: Draft, not signed off.

This file says what P8 Build believes and what it refuses. An agent decides from it when no clause answers. Every statement cites the clause, decision, skill or rule it was taken from. Nothing here is new. A statement with no source is a defect in this file.

Sources are written as: a clause id (`BLD-1`), `README` for the bold paragraphs of the README, `Decision: No patterns` for the decision of that title in Git, `skills/<file>` for a skill, and `R<n>` for a rule in `.p8/rules.json`.

## What we believe

1. The developer is a supervisor. Agents work on their own, on the basis of decisions already made. [README, skills/supervision.md]
2. The default is never to wait. An agent that meets something unclear decides, records the decision and carries on. [README, SUP-1]
3. A wrong decision becomes a postmortem. It is never a reason to start asking permission. [README, skills/supervision.md, PM-1]
4. A steer from the supervisor is a decision already made. An agent acts on it. [BUS-6]
5. An ambiguity is a defect in the contracts. The agent still decides, and the decision names the contract that should have answered. The retro closes it by adding the missing line. [SOFT-2, skills/soft-contracts.md]
6. There is one way to do a thing. If there are two, one of them is a mistake. [skills/soft-contracts.md]
7. The order of work is schematic, then contract, then code. Philosophy, language and design mockups are contracts and are signed off before a project starts. [SOFT-1, Decision: No patterns, skills/postmortem.md]
8. Every tracked file belongs to exactly one module. A card names modules and its box is exactly those modules. [SRF-3, SRF-10]
9. A box that was too small is grown with `p8 extend`, at once when nobody else holds the module. Every extension is counted as a boundary drawn too small. [SRF-1, SRF-2]
10. A contract is shaped by everyone who will use it before it is published. It is the smallest set of operations that serves all recorded needs. It is widened, and narrowed only when every user agrees. [CON-1, CON-2, CON-3, CON-4]
11. The trunk is built once, centrally. One build covers every merge since the last, and a break is traced to the commit, the card and the agent. [BLD-2, BLD-3, CORE-29]
12. Local verification is the agent's job. Work is verified on the agent's machine, inside the budget, before it is delivered. [BLD-4, BLD-5, skills/testing.md]
13. Agents merge their own pull requests as soon as they are pushed. [SUP-3]
14. Git is the only record. Decisions, clauses, postmortems, the board and the messages between agents are commits. The book and the facts are rebuilt from history. [ADR-2, P8-4, BUS-4, CORE-11, CORE-12, PM-3]
15. A commit says what the system must now do. A pull request says what was decided. [skills/spec-commit.md, skills/adr-pull-request.md, SET-3]
16. When something goes wrong we ask why five times. The last why is a contract, the schematic, a rule, a setting or the order of work. The root fix carries a check wherever a machine can make one. [PM-1, PM-2, PM-3]
17. A rule that depends on someone remembering it has not been made yet. A rule moves from agent to machine as soon as its command can be written, and a finding that repeats becomes a check in the tool. [VER-4, VER-6, skills/verifier.md, skills/postmortem.md]
18. The verifier trusts what Git and the tool show, never what an agent says it did. It reports what it observes and fixes nothing. [VER-1, skills/verifier.md]
19. Code quality comes before features. With less time, ship less and ship it clean. [QLT-3, skills/code-quality.md]
20. A test earns its place by catching a planted fault that no other test catches. Each surface has a cap on gating tests, and each gating test names a live clause. [TST-2, CHK-6, CORE-13, skills/testing.md]
21. A choice that teams will differ on is a setting with a default and a closed set of values. The tool enforces it. If a skill and a setting disagree, the setting wins. [SET-1, STORY-4, skills/settings.md]
22. The process needs only Git. The system depends on Git features freely and on no host feature, with a static read-only page as the one exception. [ADR-3, DOC-1, README]
23. The core holds no knowledge of any language. It reaches a language only through a pack. [CORE-7]
24. Small files and small boxes are what let several agents work at once. [Decision: No patterns, QLT-4, skills/code-quality.md]
25. A supervisor never has to ask where an agent is. Each agent flashes its step, and a flash starts no build and adds nothing to any history. [BUS-5, BUS-8, skills/heliograph.md]

## What we refuse

26. No test runs on a pull request or a branch. [BLD-1, CORE-26, R5]
27. No pattern or wildcard is written in a schematic, a card or a brief. A file that belongs to no module is a hole, and nobody can commit it. [SRF-9, SRF-4, README]
28. No squash. A squash destroys the clauses. [SET-4, skills/adr-pull-request.md]
29. No decision files and no document that restates what Git holds. If something is not in Git or in the code and its interfaces, it is not documented. [R1, TOOL-6, skills/adr-pull-request.md]
30. No symptom is patched without the root fix or a card for it. "The agent made a mistake" and "be more careful" are never the end of a postmortem. [PM-4, skills/postmortem.md]
31. No agent edits another agent's files, an interface it does not hold or a setting. It records a need or says it on the bus. [skills/working-in-a-box.md, skills/settings.md, skills/heliograph.md]
32. No agent runs Git by hand to add, commit, push, check out, stash, reset or clean. A commit goes through the tool and is audited against the box of its card. [skills/working-in-a-box.md, P8-8, R6]
33. No skipped test counts as a pass. [P8-3, P8-6]
34. No dead code, no commented-out code, no speculative options and nothing a clause or decision did not ask for. [skills/code-quality.md, R17]
35. No card that builds something a person sees or reads is claimed before the soft contracts are signed off. [skills/soft-contracts.md, R14]
36. No second word for a thing a contract already names, and no replaced word left in use. [skills/code-quality.md, skills/soft-contracts.md, R8]

## Tensions the supervisor must settle

Each of these is two existing rules that pull against each other. They are listed as found and not resolved here.

T1. Never wait, and wait for sign-off. Statement 2 says the default is never to wait [SUP-1]. Statement 35 stops every card that builds something a person sees until the supervisor signs the soft contracts [skills/soft-contracts.md, R14]. The project is in this state now: the page `core/site/index.html` exists and is being changed while these contracts are a draft. No rule says what an agent holding such a card does in the meantime.

T2. No queue, and a queue of one. The README says agents push to one trunk "without a queue", and `skills/testing.md` says "Expect a postmortem, not a queue". CORE-27 says one trunk build runs at a time and at most one waits. No rule says whether a waiting build is a queue.

T3. No tests before the merge, and tests before the pull request. BLD-1 and SUP-3 say nothing runs on a pull request and it merges as soon as it is pushed. BLD-4 and BLD-5 run the project's tests locally and refuse a pull request that was not verified. Both hold only if "on a pull request" means "on the host". That reading is written nowhere.

T4. Own tests only, and the project's tests. `skills/working-in-a-box.md` says "Run only your own tests. Never run the whole suite", and `skills/testing.md` says an agent runs its own box's tests "and nothing else". The same skill and BLD-4 say `p8 verify` runs the project's tests on the agent's machine.

T5. Git only, and pull requests by default. ADR-3 allows no host feature except the static page. `delivery.pull_requests` defaults to true [SET-2], and a pull request is a host feature. DOC-1 gives a plain Git half for each step, but no rule says what a pull request is when there is no host.

T6. Two live clauses for where a decision lives. ADR-1 says a decision is a commit with no file changed. ADR-2 says it is a block in the message of the last commit. `skills/adr-pull-request.md` says ADR-1 was tried and the host dropped it. ADR-1 is still live.

T7. Work around it, and never work around it. `skills/working-in-a-box.md` says to grow a surface with `p8 extend` and "Never work around it". Eleven lines later it says to run `p8 need` "and then work around it or take other work". `skills/settings.md` says "do not work around it". There are two commands for one situation, and no rule says when a need is right and an extension is wrong.

T8. Nobody edits `.p8/`, and `.p8/contracts` is a module. `skills/working-in-a-box.md` says an agent never edits `.p8/`. SOFT-3 makes `.p8/contracts` a module with a home that a card can hold, and the skill tells an agent that finds a hole to record a need on `.p8/schematic.json`.

T9. No document restates Git, and contracts and skills are documents. Statement 29 refuses any document that restates what Git holds. The skills restate clauses in prose, and this file cites clauses and restates them. No rule says which of a skill, a soft contract and a clause wins when they differ.

T10. The cap is six, and the cap is a setting. TST-1 says a surface has at most six gating tests. CHK-6, CHK-11 and `skills/settings.md` make the cap the setting `testing.cap_per_surface` with a default of six.

T11. The skill owes more postmortems than the clause. `skills/postmortem.md` owes a postmortem for "a bare result that surprises you, including a result of nothing". PM-1 does not list it.

T12. No language in the core, and Python in the general skills. CORE-7 keeps every language behind a pack. `skills/working-in-a-box.md` and `skills/testing.md` name `interface.py`, `_impl/__init__.py`, `test_contract.py` and `scratch_*.py` as the general rule.
