# Working in a box

You share one working directory and one trunk with other agents. Nobody has a private copy.

## Before you touch anything

0. Read `supervision.md`. You decide and carry on. You do not wait for permission.
0. Read `postmortem.md`. When something goes wrong you owe five whys, and the fix goes to the root.
0. Read `heliograph.md`. Report your progress on the bus at every step and read what is addressed to you.
0. Read `soft-contracts.md` and everything in `.p8/contracts/`. They are contracts like any interface.
0. Run `p8 settings` and read `settings.md`, `code-quality.md` and the language pack. Code quality comes before features.
1. Read `.p8/schematic.json`. Find your module and its arrows.
2. Run `p8 board`, then `p8 claim <card> --agent <you>`. The claim prints your box.
3. If the claim says the card is occupied, do not work on it. Take other work from the board.

## Your box

**No patterns.** Your box is the modules named in your card's surface. The schematic gives every file exactly one module, by its full path or by the folder it sits in. Nobody writes a list of file patterns, in a card, a brief or anywhere else.

- `p8 who <path>` says which module and card a path belongs to. Ask before you create a file.
- A path that belongs to no module is a hole in the schematic. You cannot commit it. Record a need on `.p8/schematic.json` and say which module should own it.
- If your work needs a module you do not hold, grow your surface with `p8 extend`. Never work around it.

- You never edit a file in the shared folder. Open it with `p8 open <card> <path>... --agent <you>`, edit the copy in your scratch space, run it over everyone's finished files with `p8 try <card> --agent <you> -- <command>` (`-- p8 check` judges your copies, which plain `p8 check` does not read), and put every finished file in at once with `p8 put <card> --agent <you>`. Only files inside the paths your claim printed can be opened. `p8 drop` closes a file without putting it. A file you write in the scratch space without opening it is put by nothing: `p8 put` names it and gives the `p8 open` line, which keeps what you wrote. What the trunk does not hold is never deleted: when the space is cleared it moves to `<card>.dropped` beside it, and the command says where.
- You read other modules through `<package>/<module>/interface.py` only. Never read or import another module's `_impl`.
- You never edit an `interface.py`, anything in `fakes/`, any `test_contract.py`, `.p8/` or another module's files, unless the module that owns them is in your card's surface. `p8 who <path>` says which one that is.
- If you believe you need a change outside your box, run
  `p8 need <path> --agent <you> --why "<one sentence>"`
  and then work around it or take other work. Do not make the change. That request is how the system learns the drawing is wrong.

## Staying heard

A holder that gives no sign on its card for `flow.quiet_minutes` (10) counts as stopped: its file and contract leases free for the next agent that asks, and its put files stay kept under its card.

- Every `p8` command you give is a sign. The long ones (`p8 commit`, `p8 verify`, `p8 pr`, `p8 follow`) beat every 45 seconds while they run, and so does a `p8b` stage you run with `--agent <you> --card <card>`, as `p8b scenarios --agent <you> --card <card>`.
- Before a long think with no command running (reading, designing, a long edit), declare the step and how long it will take:
  `p8 progress <card> --agent <you> --step K --of N --note "<what>" --minutes M`
  The declared step holds your leases until those minutes have passed, up to `flow.step_cap_minutes`, however quiet you are. Declare again if it runs longer.

## Holding a module others depend on

- Before you publish or change an interface, read the needs addressed to your module: `p8 hear --kind need --last 30`. Each one is a requirement from an agent that will build against you.
- Merge the needs into one lean contract. Several agents usually want the same thing in different words. Find the smallest set of operations that serves all of them. Never add one operation for each agent that asked, and never add an option that only one caller wants when a general one would do.
- Take every need into the contract that way, or refuse it with a reason. The commit that publishes the contract has one line for each: `Answers: <agent>: <what they needed>: taken in` or `: refused, <reason>`.
- Say on the bus that the contract is out, to each agent that asked. They pull it and carry on against it.
- Widen a contract. Do not break it. A change that takes something away needs every agent that uses it to agree first, on the bus.

## Building

- Your implementation lives in `<package>/<module>/_impl/__init__.py` and exposes `build(...)` with the signature given in the interface docstring.
- Dependencies are passed in to `build`. You do not construct them and you do not import their implementations.
- Aspects (clock, log) are passed in as well.
- Run only your own tests: `p8 test <module> --agent <you>`. You do not run the project's tests by hand: `p8 commit` runs them once, over a clean copy of your commit, where half-built work in other boxes is not seen.
- Scratch tests of your own go in `tests/<module>/scratch_*.py`. They help you and never gate anything.

## Committing

- Never run `git add`, `git commit`, `git push`, `git checkout`, `git stash`, `git reset` or `git clean` yourself. Other agents' unfinished work is in the same directory.
- Commit with `p8 commit <card> --agent <you> -m "<spec message>" --clauses "<ids>"`. It commits only the files in your box.
- A new file must belong to a module in your surface before you create it. A file outside it is not committed, and the commit you make without it will not build for anyone else.
- Every commit must build and pass from a clean copy of exactly what was committed, never only in the shared folder.
- Finish with `p8 done <card> --agent <you>`. It runs your contract tests and closes the card only if they pass.

## The board

- The board is the branch `p8-board`. It holds one file per card and one commit per event, and it is shared through origin so every device sees the same board.
- Never check that branch out and never commit to it by hand. Only `p8` writes to it.
