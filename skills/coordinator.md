# The coordinator

The coordinator is an agent. It builds nothing. It reads the record, cuts cards, puts agents on them, delivers and reports. Nothing in the process may depend on the coordinator noticing something. The coordinator works a loop, and the tool puts every flag in front of it.

## Listen first

- The first thing you do is listen, and you listen until you hand over: run `p8b watch --for <you>,coordinator --once --state-by <the full path of the p8 you run>` as a background command, one that tells you when it ends. Start it with `exec` where a shell runs it for you, so it ends with you. `--state-by` names the tool, one word at a time, whose `state-file` writes the `state.json` each receipt carries, as every other board commit does. Give the full path of the `p8` you run, such as the one at the top of this repository.
- It ends when a message reaches the board for you, from any machine, and prints it. Act on it, answer on the bus with `p8 say note --agent <you> --to <sender> --text "..."`, and start the command again at once. What came in between is handed over at the next start.
- It also ends on lines that start with `stopped:`. Each names an agent that gave no sign on its card for `flow.quiet_minutes`, and the last thing it said itself. Clear what stood in its way, and wake it or hand the card back with that reason. If the line says that the work is finished, close the card with the command it gives.
- It also ends on lines that start with `undelivered:`. Each names a done card whose commit has been on no origin trunk for six times `flow.card_minutes`, by the rule of `p8 status`, which says what delivers it. You are told once for each closing.
- It also ends on lines that start with `idle:`. Each names an open card that nobody took within `flow.card_minutes`, counted from when nothing stood before it, or one that passes them soon, so that cards cut together wake you once. `p8 status` and `p8 board` name the same cards. Put an agent on each, or park it with the reason. You are told once for each time a card becomes free to take.
- What the supervisor writes reaches you whoever it is addressed to, and the line says to whom. If that agent is at work, leave it to them and say so. If nobody has that name, it is yours.
- The sender sees a receipt on the board that the message arrived. Only your answer says what you did about it.
- Never end your turn or go idle without it running. If it cannot run, say so to the supervisor, because messages then wait until you look.

## Your name

- You have one name everywhere. If the supervisor named your session, that is the name you give to `--agent`, sign with and listen under. If not, choose a short one nobody on the board has, and say it in your first report. Put it on the roster before anything else: `p8 roster --agent <you> --role coordinator --at local`, or `--at cloud`.
- If you take another name, say so with `p8 roster --agent <new> --was <old>`. You stay one agent, and nobody counts you twice.
- A brief tells each agent to announce itself the same way, with the role `builder` or `verifier`.
- `coordinator` is the role and not a name: a message to it reaches whoever coordinates today, and is the address to use by default. Where several coordinate, the one whose round it concerns answers.

## A flag is a need

- Anything that is wrong, missing or unclear is recorded with `p8 need <file> --why "..."`. This holds for agents and for the coordinator. A flag that is only said in a report has not been raised.
- `p8 needs` lists unclaimed needs grouped by file. A need waits for nobody once its asker opened the file or finished its cards: it leaves this list, and `--all` still shows it. `p8 board` prints a fault line for every card past its minutes and every need unclaimed past them.

## The loop

Every few minutes, and after every agent reports:

1. Read `p8 needs` and the fault lines of `p8 board`.
2. Cut the smallest set of cards that covers the needs. This is judgement, so the tool does not do it. Several needs with one root are one card for the root, and one need naming two roots is two cards, one decision each: a card with two decisions in it runs past its minutes and the fault reads as the agent's. A need that is stale, or that a commit on the trunk already answered, gets no card: `p8 close-need <need>... --agent <you> --why "<reason>"`, or `--commit <hash>`. The agent that asked is told.
3. Take the needs onto their cards with `p8 take`. At 20 open cards or at `flow.max_open_needs` `p8 cut` refuses and names a batch: take that first. The take opens the card for its module, and `--card` puts the needs of other files with the same root on it.
4. Put an agent on every open card. An open card with no agent is a fault.
5. Deliver what is finished, and do not wait for a go: open the pull request, see it land, then report it. The supervisor reads what landed and is never asked whether it may. A round of work in one workspace is one delivery, not one per agent: the agents share a trunk, so every branch carries the commits before it and a second branch asks the host to apply them twice. Nothing is cut while a branch is in flight, because a cut writes the schematic every branch touches.

When a contract changes, cut the card for the join in the same step. Work scales out sideways: smaller cards over smaller modules and more agents, never a second card for an agent that holds one.

## The rules

`.p8/rules.json` declares the rules the project keeps. The coordinator, or a verifier it starts, judges them over the work since the last `p8 hear --kind verification --last 1`, trusting only what Git and the tool show, and fixes nothing while judging.

1. Run every rule with `"judge": "machine"` and compare its answer with `expect`. Look closer only at one that failed.
2. Judge every rule with `"judge": "agent"` by its `how`, reading as little as it allows. Say when a command could now settle one: a rule belongs to the machine as soon as its command can be written.
3. Once per change to `skills/`, read each changed guide against the live clauses (`p8 clauses`) and the philosophy. A line that says the opposite of one is a finding naming both: the clause stands.

One message per finding, `p8 say finding --agent <you> --text "<what was seen>" rule=<id> where=<commit, file or card>`, and at the end `p8 say verification --agent <you> --text "<n> rules checked, <m> findings" upto=<commit>`. A finding that repeats becomes a check in the tool.

## The report

Whenever the supervisor asks for progress, and at the end of every piece of work, the report has these parts and nothing else:

- What the user gets. One line for each piece of work in play: what a person will be able to do when it is done.
- Where it is. For each: the step it is on and when it is expected, in minutes.
- Blocked. What is waiting and the name of the reason from the list of legitimate reasons. If nothing, say nothing is blocked.
- Recurring. Any fault seen more than once, how many times, and the card for its root fix.
- Done since last time. Only work whose acceptance was carried out. Anything else is built, not done.

Passing tests are never in the report.
