# ADR: Depend on Git heavily and on GitHub slowly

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

Features of GitHub are not used for now. The system is made to depend on Git heavily and on GitHub slowly.

- The one exception is Pages. It serves a read-only view of data files the build writes. The view is a folder of static files, so any static host can serve it and it opens from disk as well.
- A pull request is a branch pushed by `p8 pr` with an ADR file in `adr/`. That part is Git. Opening and merging it is whatever the host offers, a pull request on GitHub or a merge request elsewhere. With no host at all, the branch is merged by hand and the ADR file is still the record.
- Branch rules, pull request templates, CODEOWNERS and Releases are left alone until there is a reason. Each would need a plain Git equivalent first, such as the pre-push hook that already holds the pull request setting.
- Hosted runners run the same single build command a developer runs. The workflow file is a thin wrapper, so another host's runner needs only its own wrapper.

## Consequences

- Nothing the system knows may live only in a host feature.
- Every host feature that is adopted later states what a team does without it.
- Each adopted Git feature needs a reason. The list is not a goal.
- Notes and other private refs do not pass through every proxy. The board already had to move to a branch for that reason, and notes may need the same.
- A team on another host, or on a bare Git server, can run the whole process. They lose the hosted page and the pull request screen and nothing else.

## Alternatives rejected

- Our own bisect, hooks or sign-off records. Git's versions exist and are understood.
- Treating GitHub as the platform. The process should outlive a change of host and should work for teams that are not on GitHub.
