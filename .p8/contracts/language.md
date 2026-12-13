# Language of P8 Build

Status: Draft, not signed off.

One word for one thing, in the page, the code, the skills and the commits. The meanings below are taken from the skills, the clauses and the decisions as they stand. Where the sources use two words for one thing, this draft keeps the word the clauses use most and lists the other under "Drift found" for the supervisor to confirm.

## Words we use

### People and agents

- **supervisor**: the person who signs off contracts, steers and holds the retro. The developer's only role.
- **agent**: a worker that claims a card, builds inside its box and decides for itself.
- **holder**: the agent that holds a card, and through it the modules of that card.
- **verifier**: the one agent that changes no file and reports what it observes against the rules.

### The schematic

- **schematic**: the file `.p8/schematic.json`, which lists the modules, their homes and the arrows between them.
- **module**: one named part of the system in the schematic. Every tracked file belongs to exactly one.
- **home**: a folder that a module owns. A file under it belongs to that module, the deepest home winning.
- **arrow**: a line in the schematic from a module to a module it uses. An import with no arrow is a violation.
- **layer**: the kind of a module in the schematic, such as aspect or utility.
- **aspect**: a module every other module may be given without an arrow, such as the clock and the log.
- **hole**: a file that belongs to no module. Nobody can commit it.
- **topology**: what the schematic draws: the modules, the global types, the things and the edges between them.
- **thing**: anything shared that crosses a module's boundary and is not code: a type, a ref, a file, a setting, an environment variable or a command. It is named by what it is and its name, as `ref p8-board`.
- **owner**: the one module a thing belongs to. Only a module owns; an agent holds.
- **edge**: a line in the schematic from a module to a thing it reads, writes or runs, or from a module to a module it hands a value of a global type. An arrow is the edge of an import.
- **flow**: an edge that carries a value of a global type. Its direction is part of it.
- **global type**: a type defined once in the types module, from which the code of every side is generated.
- **crossing**: one place where code reaches a thing. A crossing with no edge is a hole in the topology.
- **culture**: what the manifesto imposes on every module and the schematic does not draw: style, format, design language, words, toolchain and environment.
- **dynamics**: claims of order and time over the topology, checked against the board's record.

### Cards and boxes

- **card**: one piece of work on the board. It names the modules it works on.
- **surface**: the list of modules a card names.
- **box**: the files an agent may create and edit while it holds a card. It is exactly the files of the card's surface.
- **claim**: the message that puts a card in an agent's hands.
- **occupied**: said of a card another agent already holds.
- **park**: to move a card off the board with a reason. A parked card is on the roadmap.
- **roadmap**: the list of parked cards with their reasons, printed by `p8 roadmap`.
- **need**: a recorded statement that an agent requires something outside its box, or something from a contract before it is published.
- **extend**: to add one module to the surface of a card with `p8 extend`. An extension is counted as a boundary drawn too small.
- **leak**: work that needed something outside its surface.
- **brief**: the numbered steps an agent is given for a card.

### Contracts

- **contract**: what a module promises to those who use it: its operations, its errors and its clauses.
- **interface**: the file that states a module's contract in code.
- **fake**: a stand-in that passes a contract, used by other agents until the module is built.
- **clause**: one statement that something must behave a certain way, with an id such as `STK-2`. It is introduced by a `Clause:` line in a commit message.
- **live**: said of a clause that no later commit has superseded.
- **supersede**: to end a clause with a `Supersedes:` line in a later commit.
- **acceptance story**: a clause that states what a person can do with the whole system.
- **soft contract**: a contract that is not code: the philosophy, the language or the design language.
- **philosophy**: the soft contract that says what the product believes and refuses.
- **language**: the soft contract that fixes the words. This file.
- **design language**: the soft contract that fixes how the product looks and behaves, as HTML mockups.
- **mockup**: an HTML file in `.p8/contracts/design` that is the contract for a look.
- **signed off**: confirmed by the supervisor. Before that a contract is a draft.

### Commits and decisions

- **spec commit**: a commit whose message says what the system must now do.
- **decision**: a choice that shapes the system. It lives in Git as a block that starts with `Decision:` in the last commit of its pull request. A choice an agent records with `p8 decide` is also a decision, and is closed at the retro.
- **ADR**: the shape a pull request is written in: Context, Decision, Consequences, Alternatives rejected.
- **pull request**: the delivery of work to the trunk, written as an ADR.
- **trunk**: the one line of history every agent delivers to. The branch main on origin.
- **workspace**: the one working folder the agents share.
- **follow**: to bring the workspace in step with the trunk after a pull request lands.

### Building and checking

- **verify**: to run the schematic check and the project's tests on the agent's own machine, on the committed work, inside the budget.
- **trunk build**: the one central build of the trunk. It covers every merge since the last.
- **stage**: one step of a build: check, test, faults, book, db, trunk. A stage gates or only reports.
- **gate**: to be able to fail a build. A gating test is a test that can.
- **scratch test**: a test that helps its author and gates nothing.
- **trace**: to find the first bad commit of a failed trunk build by bisect.
- **break**: a trunk build that failed.
- **clean checkout**: the committed work alone, in a folder with nothing else in it.
- **planted fault**: one small fault put into the code to see which tests catch it.
- **fault planter**: the tool that plants faults.
- **pack**: the command through which the core reaches one language. Also the skill that holds the rules for that language.
- **core**: the builder, `p8b`. It holds no knowledge of any language.
- **tool**: the command `p8`, which holds the board, claims, commits and checks.
- **book**: the documentation rebuilt from Git history: the schematic, the live clauses, the acceptance stories and the decisions.
- **facts**: the file rebuilt whole from Git history on every build.
- **site**: the read-only output of `p8b site` for one project, published as the branch `p8-site`.
- **page**: the one HTML file of the site.
- **setting**: a choice a team makes and the tool enforces, with a default and a closed set of values.
- **skill**: a file of rules agents follow.
- **rule**: one line of `.p8/rules.json` that the project holds itself to, judged by a machine or by an agent.
- **violation**: one failure reported by the check stage.
- **finding**: one message from the verifier naming a rule and where it was seen broken.

### Messages

- **Heliograph**: the name of the message bus.
- **bus**: the two channels in Git that carry every message between agents, the supervisor and the tools.
- **message**: one thing said on the bus, with a kind.
- **record**: the channel that keeps every message as one commit for good. The branch `p8-board`.
- **signal**: the channel that keeps only the latest. The branch `p8-now`, always one commit.
- **flash**: one overwrite of an agent's file on the signal. Progress is flashed.
- **progress**: the step an agent is at on a card, as step K of N with a few words.
- **steer**: a message from the supervisor. It is a decision already made.
- **board**: the cards and who holds them, kept on the record.

### When things go wrong

- **postmortem**: the message of the commit that makes a root fix. It holds what happened, the five whys, what was missing and what now checks it.
- **five whys**: asking why of each answer until the cause is a contract, the schematic, a rule, a setting or the order of work.
- **root fix**: the change at the cause a postmortem ends at.
- **symptom**: the place a fault showed up.
- **retro**: the meeting between the supervisor and the agents, where decisions are confirmed or overturned and each is closed by a line in a contract, a setting or a clause.

## Words we do not use

- **The first name of the bus**, the word rule R8 searches for. Say Heliograph or the bus. The word is not written here, because R8 searches `.p8` and would fail on it.
- **ADR file**, **ADR folder**, **decision file**. A decision is a block in a commit message. Say decision.
- **pattern**, **wildcard**, **glob**. Nothing in a schematic, a card or a brief is one. Say module, home or the full path.
- **queue**, as a normal thing. It is used only for what the process removes or refuses.
- **hot fix**. Say root fix, or say that a symptom was patched and name the card for the root fix.
- **fix**, **wip**, **update**, **changes**, **misc** as the subject of a commit. Say what is now true.
- **squash**. It is never offered.
- **be more careful**, **the agent made a mistake** as a cause. Say what let the mistake through.
- **ask permission**, **blocked**, **waiting on**. Say the decision that was made, or the need that was recorded.
- **owner**, for whoever has a card. Say holder. A module is the owner of a thing.
- **ticket**, **task**, **issue**. Say card.
- **developer**, for the person's role. Say supervisor.
- **drawing**. Say schematic.
- **request**, for something asked outside a box. Say need.
- **retire**, for a clause. Say supersede.
- **master builder**, **the builder**. Say the core.
- **clean copy**, **spare checkout**. Say clean checkout.
- **working directory**, **shared folder**. Say workspace.
- **whole suite**. Say the project's tests.
- **part**, for a module. Say module.
- **collision**. Say a card found occupied.

## Drift found

Each entry is two or more words for one thing in the sources as they stand. The first word is the one this draft keeps.

1. supervisor / developer. `README.md` and `skills/supervision.md` ("The developer is a supervisor").
2. box / surface / boundary. `skills/working-in-a-box.md` uses "your box", "your card's surface" and "grow your surface" for the same set. `skills/postmortem.md` has "a boundary leaks" and "outside its surface". SRF-1 has "grows its box" and "holds that surface" in one clause, and SRF-2 has "boundary".
3. surface / module, as the unit a test cap applies to. `skills/testing.md` ("each surface may have at most") and `skills/settings.md` (`testing.cap_per_surface`) mean one module. In `skills/working-in-a-box.md` a surface is the list of modules on a card. This is one word for two things.
4. workspace / working directory / shared folder. `skills/adr-pull-request.md` and `skills/testing.md` say workspace. `skills/working-in-a-box.md` says "working directory" and "the shared folder". `README.md` uses workspace and working directory.
5. clean checkout / clean copy / spare checkout. `skills/postmortem.md` and `skills/working-in-a-box.md` say "clean copy". BLD-8 and R9b say "clean checkout". BLD-6 says "spare checkout".
6. schematic / drawing. `skills/working-in-a-box.md` ("the drawing is wrong") and `README.md` ("a signed-off drawing").
7. need / request. `skills/working-in-a-box.md` ("That request"), `skills/heliograph.md` ("requests"), `skills/supervision.md` ("requests outside a box"), SUP-2 and R16.
8. supersede / retire. `skills/spec-commit.md` ("A later commit retires one with `Supersedes:`").
9. core / builder / master builder. `skills/heliograph.md` ("the builder"), `README.md` ("the OCaml master builder"), P8-7 ("the builder").
10. record / board / bus branch / event log. `skills/heliograph.md` calls the branch `p8-board` the record. `skills/working-in-a-box.md` says "the board is the branch `p8-board`". BUS-4 says "the bus branch". P8-4 says "the board and its event log".
11. bus / Heliograph. Only `skills/heliograph.md` uses the name. `skills/postmortem.md`, `skills/verifier.md` and `skills/working-in-a-box.md` say "the bus".
12. contract / interface. `skills/working-in-a-box.md` ("publish or change an interface", "one lean contract") and `skills/code-quality.md` use both for what a holder publishes.
13. decision / ADR / description. `skills/adr-pull-request.md` uses all three for the text of a pull request. `skills/supervision.md` uses decision also for what `p8 decide` records.
14. module / part. `skills/code-quality.md` ("What a part needs is passed in to `build`").
15. the project's tests / the whole suite. `skills/testing.md` uses both. `skills/working-in-a-box.md` says "the whole suite".
16. occupied / collision. `skills/supervision.md` and `skills/working-in-a-box.md` say a card is occupied. SUP-2 says collision.
17. trace / find-break / bisect. `skills/testing.md` (`p8 find-break`), `skills/adr-pull-request.md` ("traced back"), BLD-3 and CORE-29.
18. trunk / main. `README.md` and `skills/adr-pull-request.md` use "the trunk" and "main on origin" for the same branch.
19. page / site. CORE-18 to CORE-22 and SITE-9 use both. This draft keeps both with separate meanings: the site is the output, the page is its one HTML file.
20. hot fix. `skills/postmortem.md` uses the word once, in "Never a hot fix alone", as the name of the thing it refuses. It has no second word there, but it is on the list of words we do not use.
