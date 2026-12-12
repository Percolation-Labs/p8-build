# ADR: Stay low tech and postpone any complicated app

## Context

The board, the schematic and the book could each grow into an application with its own server, accounts and storage. The process itself is still being found. An app built now would fix choices that are not yet understood. It would also bring questions of privacy and access that have nothing to do with whether parallel development works.

## Decision

P8 Build stays as low tech as possible. Git, plain files, a command-line tool and GitHub are the whole system. The board is a branch that is read in GitHub. No hosted app, no server and no separate database service is built for now.

Privacy and access control are not a concern at this stage. The board, the event log and the agents' names sit in the repository in the open, for anyone who can read the repository.

This decision may change.

## Consequences

- Anything the system knows must be readable with Git and a text viewer. A feature that needs a server waits.
- Interfaces such as the tappable schematic stay thin readers over data the tool exports. They hold no state of their own.
- Whoever can read the repository can read the whole board and its history. A team that needs that restricted cannot use P8 Build yet.
- The decision is revisited when a real use needs something Git cannot hold or cannot keep private.

## Alternatives rejected

- A board application now. It would be built before the process is settled and would pull effort from the question that matters.
- Settling privacy and access first. It would slow the work for a risk that does not exist while the only users are the people building it.
