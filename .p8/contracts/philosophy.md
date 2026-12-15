# Philosophy of P8 Build

Status: Signed off by the supervisor on 2026-12-12. Every tension in the first draft is settled.

This file says what P8 Build believes and what it refuses. An agent decides from it when no clause answers. Every statement cites the clause, decision, skill or rule it was taken from. Nothing here is new. A statement with no source is a defect in this file.

Sources are written as: a clause id (`BLD-1`), `README` for the project overview, `Decision: No patterns` for the decision of that title in Git, `skills/<file>` for a skill, and `R<n>` for a rule in `.p8/rules.json`.

## First

Done means the thing the user cares about has been seen to work in the real world. Passing tests are assumed and are never the news. Every piece of work has an acceptance: what a person can now do that they could not do before, stated in their terms. It comes up from the contracts and decisions the work serves. Before starting, an agent asks what the user cares about here. Before saying done, the agent carries out that acceptance as the user would and reports what happened. Work whose acceptance has not been carried out is reported as built, never as done. [PHIL-16]

## What we believe

1. The developer is a supervisor. Agents work on their own, on the basis of decisions already made. [README, skills/working-in-a-box.md]
2. The default is never to wait. An agent that meets something unclear decides, records the decision and carries on. [README, SUP-1]
3. A wrong decision becomes a postmortem. It is never a reason to start asking permission. [README, skills/working-in-a-box.md, PM-1]
4. A steer from the supervisor is a decision already made. An agent acts on it. [BUS-6]
5. An ambiguity is a defect in the contracts. The agent still decides, and the decision names the contract that should have answered. Adding the missing line closes it. [SOFT-2, skills/code-quality.md]
6. There is one way to do a thing. If there are two, one of them is a mistake. [skills/code-quality.md]
7. The order of work is schematic, then contract, then code. Philosophy, language and design mockups are contracts and are signed off before a project starts. [PHIL-19, R14, Decision: No patterns, skills/working-in-a-box.md]
8. Every tracked file belongs to exactly one module. A card names modules and its box is exactly those modules. [SRF-3, SRF-10]
9. A box that was too small is grown with `p8 claim <card> --module`, at once when nobody else holds the module. Every extension is counted as a boundary drawn too small. [SRF-15, SRF-2]
10. A contract is shaped by everyone who will use it before it is published. It is the smallest set of operations that serves all recorded needs. It is widened, and narrowed only when every user agrees. [CON-1, CON-2, CON-3, CON-4]
11. The trunk is built once, centrally. One build covers every merge since the last, and a break is traced to the commit, the card and the agent. [BLD-2, BLD-3, CORE-29]
12. Local verification is the agent's job. Work is verified on the agent's machine, inside the budget, before it is delivered. [BLD-4, BLD-5, skills/testing.md]
13. Agents merge their own pull requests as soon as they are pushed. [SUP-3]
14. Git is the only record. Decisions, clauses, postmortems, the board and the messages between agents are commits. [ADR-2, P8-4, BUS-4, PM-3]
15. A commit says what the system must now do. A pull request says what was decided. [skills/adr-pull-request.md, SET-3]
16. When something goes wrong we ask why five times. The last why is a contract, the schematic, a rule, a setting or the order of work. The root fix carries a check wherever a machine can make one. [PM-1, PM-2, PM-3]
17. A rule that depends on someone remembering it has not been made yet. A rule moves from agent to machine as soon as its command can be written, and a finding that repeats becomes a check in the tool. [VER-4, VER-6, skills/coordinator.md, skills/working-in-a-box.md]
18. The verifier trusts what Git and the tool show, never what an agent says it did. It reports what it observes and fixes nothing. [VER-1, skills/coordinator.md]
19. Code quality comes before features. With less time, ship less and ship it clean. [QLT-3, skills/code-quality.md]
20. Each surface has a cap on gating tests, and each gating test names a live clause. [TST-2, CHK-35, skills/testing.md]
21. A choice that teams will differ on is a setting with a default and a closed set of values. The tool enforces it. If a skill and a setting disagree, the setting wins. [SET-1, STORY-4, skills/working-in-a-box.md]
22. Use Git wherever it can do the job. P8 extends the workflow around Git with ownership, coordination, verification and publication rules. Reuse Git commands, plumbing and established integrations before implementing equivalent machinery; a custom replacement must name the missing capability or demonstrate the constraint that requires it. The process remains host-independent, with a static read-only page as the one exception. [PHIL-49, ADR-3, DOC-1]
23. The core holds no knowledge of any language. It reaches a language only through a pack. [CORE-7]
24. Small files and small boxes are what let several agents work at once. [Decision: No patterns, QLT-4, skills/code-quality.md]
25. A supervisor never has to ask where an agent is. Each agent flashes its step, and a flash starts no build and adds nothing to any history. [BUS-5, BUS-8, skills/working-in-a-box.md]

## What we refuse

26. No test runs on a pull request or a branch. [BLD-1, CORE-26, R5]
27. No pattern or wildcard is written in a schematic, a card or a brief. A file that belongs to no module is a hole, and nobody can commit it. [SRF-9, SRF-4, README]
28. No squash. A squash destroys the clauses. [skills/adr-pull-request.md]
29. No decision files and no document that restates what Git holds. If something is not in Git or in the code and its interfaces, it is not documented. [R1, TOOL-6, skills/adr-pull-request.md]
30. No symptom is patched without the root fix or a card for it. "The agent made a mistake" and "be more careful" are never the end of a postmortem. [PM-4, skills/working-in-a-box.md]
31. No agent edits another agent's files, an interface it does not hold or a setting. It records a need or says it on the bus. [skills/working-in-a-box.md]
32. Git inspection is part of normal work. An agent does not bypass the coordinated operations that protect the shared working tree, shared index, trunk or board. Restrictions name the protected state and the guarantee; they are not a blanket ban on Git. In the current shared workspace, commits go through P8 and are audited against the card. [PHIL-49, skills/working-in-a-box.md, P8-8]
33. No skipped test counts as a pass. [P8-3, P8-6]
34. No dead code, no commented-out code, no speculative options and nothing a clause or decision did not ask for. [skills/code-quality.md, R17]
35. No card that builds something a person sees or reads is claimed before the soft contracts are signed off. [skills/code-quality.md, R14]
36. No second word for a thing a contract already names, and no replaced word left in use. [skills/code-quality.md, R8]

## Settled

These were tensions in the first draft. The supervisor asked for the plain ones to be settled, and each is now one line.

37. A trunk build that waits behind another is not a queue. No agent and no merge waits on it, and the waiting build covers every merge since. [CORE-27, PHIL-1]
38. "On a pull request" means on the host. An agent runs the project's tests on its own machine before it delivers. [BLD-1, BLD-4, PHIL-2]
39. While building, an agent runs only the tests of its own surface. Before delivering, `p8 verify` runs the project's tests once. [BLD-4, PHIL-3]
40. A decision lives in the message of the last commit of a pull request. The empty decision commit is retired. [ADR-2, PHIL-4]
41. An agent edits a file under `.p8/` only when its card holds the module that file belongs to. [SOFT-3, PHIL-5]
42. The cap on gating tests is six for each module, the same in every project. [CHK-35, PHIL-6]
43. A bare result that surprises, including a result of nothing, owes a postmortem. [PM-1, PHIL-7]
44. A general skill names no file of any language. File names belong to the language pack. [CORE-7, PHIL-8]
45. Sign-off stops work in one place only, the founding. The person accepts the founding of a project (the brief, the settings, the soft contracts, the schematic and the interfaces) by name, on the record, before the first building card is cut. After that, sign-off never stops work: an agent that meets something unclear takes the sensible default from good practice, flags that it was unclear and carries on. The flags are gone through together in a daily review, which tightens the contract or the philosophy and looks at any choice that was wrong. An agent builds against a draft contract, and a later sign-off that changes it makes cards. [SUP-1, PHIL-9, FND-4]
46. When a choice is unclear and teams could differ on it, the agent makes it a setting with a default. Nothing is lost by that. Too many settings is a thing the caps prune later. [SET-1, PHIL-10]
47. There are no exceptions to never waiting. An act that cannot be undone, such as deleting, publishing or spending, is covered by a policy set before the work starts, with a budget where money is involved. An agent acts inside the policy and never beyond it. A project with no policy for such an act does not do it. [PHIL-11]
48. A pull request is a branch whose last commit carries the decision. A host's pull request page is one way of showing that branch. With no host the same branch is merged by the same rule. [ADR-3, SET-2, PHIL-12]
49. An agent that needs a file outside its surface extends into the module at once when nobody holds it, and the extension is counted. When somebody holds it, the agent records a need for the holder and never touches it. [SRF-15, PHIL-13]
50. When they differ, a clause in Git wins over a soft contract, and a soft contract wins over a skill. A skill that differs from a clause is a fault to fix. [PHIL-14]
51. There is a short, closed list of legitimate reasons to wait. Any other wait is a fault. When asked why something is waiting, the answer is the name of the reason and nothing more. The list today has two entries. Trunk red: nothing is delivered or released from a red trunk. Founding not accepted: no building card is cut before the person has accepted the founding. A reason joins the list only by a decision of the supervisor. [PHIL-20]
52. The shared folder never holds a file in the middle of an edit. An agent edits in its own scratch space and puts a finished file into the shared folder in one step. Only the holder of a file's module can put it, so two agents never write one file. Any agent can therefore run the system at any time with its own new files and everyone else's finished ones. If two finished files disagree, that is a missing line in a contract and is fixed there. [PHIL-17]
53. Cards are small enough that work reaches the trunk often. No agent works for hours on one thing. The board is true as of the last delivery, and at any moment every agent is in exactly one of three states that the board shows: working on a card, blocked by a named reason, or just finished a card. [PHIL-18]
54. This file is the one manifesto a person can trust as the truth. It is big enough to decide from and small enough to read in one sitting, so it has a cap of 100 lines, which rule R22 holds. At the cap a statement is merged or retired before one is added, and the measure is whether an agent has ever decided from it. For a project with a face, the design language and the design mockups are its sister contracts. [CAP-3, PHIL-19]
55. A figure of cost is processor seconds, measured on a machine doing nothing else. Wall seconds say how busy the machine was, not how much work was done, so nothing is judged by them: not a budget, not a stage, not a report, not the claim that cost does not grow with age. Both are shown where a figure is printed, and the processor one is the one that decides. [PHIL-21]
56. A check runs at the earliest and cheapest point where it can fail. Nothing expensive is started before the cheap thing that would have stopped it: a run asks whether the machines and the permissions it needs are there before it builds, a commit judges the caps and the boundaries before it builds a clean copy, and a step whose work another step will throw away is not run at all. A long run names its first failure as soon as it knows, and never saves it for the end. [PHIL-22]
57. A machine runs as many agents as it can serve. More agents than that is slower than fewer, and the process knows the machine it is on rather than assuming one. [PHIL-23]
58. A thing that ends gives up what it held. A lease on a module, a lease on a file, a checkout, a scratch space, a need that the work has answered: whatever is taken for a time is released when the holding stops, by the system and not by a person. A lease has a term of its own, counted from the holder's last sign and renewed by working, and when it runs out the next agent that wants what it held takes it, recorded, rather than anything being collected on a timer. The project is careful about how things are and was careless about how they end, and every wedged workspace, stale holder and never-closed need came from that. [LEASE-1, LEASE-2]
59. A check is not a check until it has been seen to fail. Every rule, gate, story and acceptance item names the fault it was watched going red on, and one that cannot be made to fail is worse than none, because a green answer reads as proof. A check that judged nothing says so instead of passing. [R22, CHK-32, CHK-33]
60. The board has a cap, like everything else that grows. At the cap on open cards or open needs, nothing new is cut until a batch is answered, refused with its reason, or merged into one card at the level of the class it belongs to. Finding a fault is cheap and answering one fault at a time does not converge: what makes the count fall is answering the class, as one type answers every unchecked command and one rule answers every rule that could not fail. [CUT-9]
61. The surface of a module is every way something crosses its boundary, not only its imports. The schematic draws the topology: the modules, the global types and every shared thing (a ref, a file, a setting, an environment variable, a command) with the one module that owns it, and an edge for each module that reads, writes or runs a thing or hands another module a value of a global type. A crossing that is not drawn is a hole, as a file in no module is, and the check names every one it can see. [PHIL-27]
62. No JSON is a contract. Each type that crosses a boundary is defined once, in the types module, and every side uses code generated from that one definition. JSON is at most the encoding the generated code writes, and is never written by hand at a boundary. [PHIL-28]
63. Culture is imposed from the top and is not drawn: the style and format of code and text, the design language, the words, and the toolchain and environment (Git, OCaml with dune, Python 3, a POSIX shell). A breach of culture is a culture fault, judged against this file, the language and the packs, and never a broken edge. [PHIL-48]
