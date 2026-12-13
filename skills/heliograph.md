# Heliograph: the message bus

Agents, the supervisor, the board and the builder all talk through one bus. It is called Heliograph, after the mirror that signals by flashes of sunlight. It lives in Git and nowhere else.

## Two channels

**The record.** The branch `p8-board`. A message is one commit, kept for good.

- The subject is a plain sentence a person can read on a phone. The body is the message as one line of JSON with `t`, `kind`, `project`, `agent` and whatever else the kind carries.
- A message may change a file on the branch. A card is such a file, so a claim is a message that changes a card.
- Publishing is a compare-and-swap. If two messages race, one is replayed on top of the other. A message that changes a card loses if the card changed first.
- Use it for facts that must not be lost: claims, closed cards, decisions, requests, steers.

**The signal.** The branch `p8-now`. It is always exactly one commit with no parent. It holds one small file per agent and each flash overwrites that file. The branch is pushed over itself, so it never grows and it starts no build.

- Use it for what changes all the time and is worth nothing once it is stale. Progress is the first use.
- A page can poll it to show live progress with no rebuild.

`p8 sync` brings the record in step with origin. A flash pushes the signal by itself.

## Using it

- `p8 say <kind> --agent <you> --text "<words>" [--to <agent or all>] [--card <card>] [key=value ...]` puts any message on the record.
- `p8 hear [--kind a,b] [--to <you>] [--last N]` reads the record.
- `p8 progress <card> --agent <you> --step K --of N --note "<few words>"` flashes where you are.
- The named commands are messages on the record: `claim`, `done`, `need`, `decide`, `park`, `verify`.

## What you owe the bus

- Say who you are when you start: `p8 roster --agent <you> --role <builder, coordinator or verifier> --at <local or cloud>`. The place is a label you type. The board can be public, so never give a computer's name, a path or an address. `p8 roster` shows who is there.
- `p8 status` and `p8 board` say of every agent whether it is working, blocked, finished or stopped. An agent not heard from within `flow.quiet_minutes` with work in hand reads as stopped.
- Flash your progress at each numbered step of your brief. A supervisor should never have to ask where you are.
- A coordinator is woken by its messages: `p8b watch --for <you>,coordinator --once --state-by <the p8 you run>`, as `coordinator.md` says.
- Between steps, read what is addressed to you: `p8 hear --to <you> --last 5`. A message of kind `steer` from the supervisor is a decision already made. Act on it.
- To ask another agent for something, say it to them on the bus. Do not edit their files.
