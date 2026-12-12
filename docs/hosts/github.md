# Recipe: P8 Build on GitHub

P8 Build depends on Git. It does not depend on GitHub. This page is a recipe for teams that host on GitHub. Every step has a plain Git half that already works without it.

## 1. Protect main

Settings, Branches, add a rule for `main`.

- Require a pull request before merging. Set required approvals to 0 if one person works with agents.
- Do not allow bypassing the rule.
- GitHub enforces branch rules on a private repository only on a paid organization plan. On the free plan the rule can be saved but does nothing until the repository is public or the plan is upgraded. Until then the hook is the only guard.

Plain Git half: the pre-push hook installed by `p8 guard` refuses a push to main in every clone that ran it.

## 2. Land pull requests by rebase

Settings, General, Pull Requests.

- Allow rebase merging.
- Turn off squash merging. A squash destroys the spec commits and their clauses.
- Merge commits may stay on if `delivery.merge` is set to `merge`.

Plain Git half: `p8 follow` brings a workspace in step with main after a pull request lands, by rebase or by merge commit.

## 3. Open a pull request

`p8 pr <name> --title "ADR: ..." --adr adr/<file>` pushes the branch `pr/<name>` and prints the link. The body of the pull request is the ADR file.

Plain Git half: the branch and the ADR file are the record. With no host the branch is merged by hand.

## 4. Run the build on a runner

`.github/workflows/p8-build.yml` runs the same single command a developer runs, `p8b build`.

Cost is kept low on purpose. The workflow runs only for pull requests, a newer push cancels the run before it, text-only changes start no run, and a run stops at ten minutes. OCaml comes from the runner's package manager, so no compiler is built.

Plain Git half: run `p8b build` anywhere.

## 5. Read the board on a phone

Open the repository in the GitHub app and switch to the branch `p8-board`. The commit list is the activity log and the files are the cards.

## Other hosts

GitLab, Gitea and a bare Git server all take steps 3 and 5 as they are. Steps 1, 2 and 4 use that host's own settings and runner, or the hook alone.
