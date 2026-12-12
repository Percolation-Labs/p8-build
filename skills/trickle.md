# Trickle: the message bus

Agents, the supervisor, the board and the builder all talk through one bus. It is called Trickle and it lives in Git.

## The protocol

- The bus is a branch, `p8-board`. A message is one commit on it.
- The subject of the commit is a plain sentence a person can read on a phone. The body is the message as one line of JSON with `t`, `kind`, `project`, `agent` and whatever else the kind carries.
- A message may also change a file on the branch. A card is such a file, so a claim is a message that changes a card.
- Publishing is a compare-and-swap on the branch. If two messages race, one is replayed on top of the other. A message that changes a card loses if the card changed first.
- `p8 sync` brings the bus in step with origin, so every clone and every device hears the same messages.
- Reading is `git log` on the branch. Nothing else stores messages.

## Using it

- `p8 say <kind> --agent <you> --text "<words>" [--to <agent or all>] [--card <card>] [key=value ...]` publishes any message.
- `p8 hear [--kind a,b] [--to <you>] [--last N]` reads them.
- The named commands are messages too: `claim`, `done`, `need`, `decide`, `progress`, `park`, `verify`.

## What you owe the bus

- At each numbered step of your brief, say how far you are: `p8 progress <card> --agent <you> --step K --of N --note "<few words>"`. The board draws it as a bar. A supervisor should never have to ask where you are.
- Between steps, read what is addressed to you: `p8 hear --to <you> --last 5`. A message of kind `steer` from the supervisor is a decision already made. Act on it.
- To ask another agent for something, say it to them on the bus. Do not edit their files.
