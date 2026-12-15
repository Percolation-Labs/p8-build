# Working in a box

You share one working directory and one trunk with other agents. Edits live in card scratch copies until they are put into the shared directory. You decide and carry on: the default is never to wait.

## Taking a card

0. Read everything in `.p8/contracts/`, then `code-quality.md`, `testing.md` and the language pack, and run `p8 settings`.
1. Say who you are: `p8 roster --agent <you> --role builder --at <local or cloud>`. The place is a label: never a computer's name, a path or an address.
2. Read `.p8/schematic.json`. Find your module and its arrows.
3. Run `p8 status --cards`, then `p8 claim <card> --agent <you>`. The claim prints your box. If the card is occupied, take other work from the board.

## Your box

**No patterns.** Your box is the modules named in your card's surface. The schematic gives every file exactly one module, by its full path or by the folder it sits in. Nobody writes a list of file patterns, in a card, a brief or anywhere else.

- `p8 who <path>` says which module and card a path belongs to. Ask before you create a file. A path in no module is a hole in the schematic that nobody can commit: record a need on `.p8/schematic.json` naming the module that should own it.
- If your work needs a module you do not hold, grow your surface with `p8 claim <card> --module <module> --why "..."`. Never work around it.
- You never edit a file in the shared folder. Open it with `p8 open <card> <path>... --agent <you>`, edit the copy in your scratch space, run it over everyone's finished files with `p8 try <card> --agent <you> -- <command>` (`-- p8 check` judges your copies, which plain `p8 check` does not read), and put every finished file in at once with `p8 put <card> --agent <you>`. To remove a file, open it, delete its copy in your scratch space and put: the put removes it from the shared folder. `p8 open <card> <path>... --agent <you> --close` closes a file without putting it. Refused a file, `p8 open ... --wait` waits until it frees. What the trunk does not hold is never deleted: when the space is cleared it moves to `<card>.dropped` beside it.
- You read other modules through their interface only. Never read or import another module's `_impl`.
- You never edit an interface, a fake, a contract test, `.p8/` or another module's files unless their module is in your surface. If you need a change outside your box, run `p8 need <path> --agent <you> --why "<one sentence>"`, then work around it or take other work. That need is how the system learns the drawing is wrong. To ask an agent for something, say it on the bus; never edit their files.

## Staying heard

A holder that gives no sign on its card for `flow.quiet_minutes` counts as stopped: its leases free for the next agent that asks, and its put files stay kept under its card.

- Every `p8` command is a sign. The long ones (`p8 commit`, `p8 verify`, `p8 pr`, `p8 follow`) beat every 45 seconds while they run, and so does a `p8b` stage run with `--agent <you> --card <card>`.
- Flash each step: `p8 progress <card> --agent <you> --step K --of N --note "<what>"`. Before a long think with no command running, add `--minutes M`: the step holds your leases until those minutes have passed, up to 100, however quiet you are.
- Between steps, read what is addressed to you: `p8 hear --to <you> --last 5`. A `steer` from the supervisor is a decision already made. Act on it.

## Deciding

- When something is unclear, take the reading that fits the decisions already made, the schematic and the settings, and carry on. Record it with `p8 say note --agent <you> --text "<the choice, and why>"`, naming the contract that should have answered it. Never leave a card idle waiting for an answer; if the work truly cannot go on, record why with `p8 need` and take other work.
- A setting is a decision too. Where one is unclear, set the sensible value with `p8 set <key> <value>`, commit it with its reasons and flag it for review. One the supervisor decided is theirs: disagree with a need. A setting wins over a guide. Never work around a setting or a cap; report it.

## When something goes wrong

- A failed trunk build, a commit that does not build from a clean copy, a finding, a wrong decision, a leaked boundary, a card past `flow.card_minutes` or a result that surprises you is owed a postmortem, by whoever caused it or else whoever found it.
- Ask why five times, each answer a fact you checked, until you reach one of: a line missing from a contract, the philosophy or the language; a boundary or a home drawn wrong in the schematic; a rule that depended on someone remembering it; a setting with the wrong default; the order of work broken. "The agent made a mistake" and "be more careful" are never the end.
- The postmortem is the message of the commit that makes the root fix: what happened, the five whys, what was missing, what changes at the root and which check now holds it, what was done at the symptom. Then `p8 say postmortem --agent <you> --text "<root cause>" commit=<fix> card=<card>`. Never patch a symptom without the root fix or a card for it.

## Committing and finishing

- Your implementation lives in `<package>/<module>/_impl/` and exposes `build(...)` as the interface says. Dependencies and aspects (clock, log) are passed in to `build`.
- Run only your own tests: `p8 test <module> --agent <you>`. Scratch tests go in `tests/<module>/scratch_*.py` and gate nothing.
- Use Git directly for inspection: `git diff`, `log`, `show`, `blame` and `status` are normal tools.
- In the shared workspace, use P8 for operations that change the shared index, working tree, trunk or board. Direct `git add`, `commit`, `checkout`, `stash`, `reset` and `clean` bypass coordination; delivery uses `p8 pr` under the project's policy. These restrictions protect shared state, not P8's command names.
- A card's scratch folder is not an independent Git worktree: do not assume Git commands run there are isolated from the shared repository. Normal Git operations in an independent repository do not need P8 wrappers; changes entering this project still go through its ownership and verification checks.
- Commit with `p8 commit <card> --agent <you> -m "<spec message>" --clauses "<ids>"`, written as `adr-pull-request.md` says. It takes only the files your card put, and checks them from a clean copy of exactly what was committed.
- Finish with `p8 done <card> --agent <you>`.
- The board is the branch `p8-board`, shared through origin. Never check it out or commit to it: only `p8` writes it.
