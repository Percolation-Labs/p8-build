# ADR: Use what Git already has before building anything

## Context

P8 Build stays low tech (ADR 0002). Git already ships several features that do jobs this system needs. GitHub adds a few more on top. Building our own versions would be waste. Leaning on GitHub features would tie the system to one host, so the two kinds are kept apart.

## Decision

Features of Git itself are used freely. They work on any host and offline.

- Commit trailers carry clause ids, the card and the agent. In use.
- Hooks enforce settings. The pre-push hook holds the pull request setting. In use.
- Bisect traces a break to the commit, card and agent that caused it. `p8 find-break` runs it in a spare worktree. In use.
- Worktrees give a throwaway checkout for bisect and for planted faults, so the shared directory is never touched. In use.
- Signed tags will record the sign-off of a schematic. Next.
- Notes will attach test and fault scores to a commit after the fact. Next.
- Sparse checkout could show an agent only its own box. Later, if boxes need it.

Features of GitHub are used only as a convenience at the edge. The system must work without each one.

- Pull requests carry the ADRs. The ADR file in `adr/` is the record, so another host loses nothing.
- Branch rules are the server-side half of the pull request setting.
- A pull request template holds the ADR headings.
- Actions run the same single build command as a developer does.
- Releases host the built tool. Pages can serve a read-only view of data the build writes.
- CODEOWNERS could mirror the boxes. Later, and only as a mirror of the schematic.

## Consequences

- Nothing the system knows may live only in a GitHub feature.
- Each adopted feature needs a reason. The list is not a goal.
- Notes and other private refs do not pass through every proxy. The board already had to move to a branch for that reason, and notes may need the same.

## Alternatives rejected

- Our own bisect, hooks or sign-off records. Git's versions exist and are understood.
- Treating GitHub as the platform. The process should outlive a change of host.
