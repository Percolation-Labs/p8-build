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

`p8 pr <name> --title "ADR: ..." --body <file>` pushes the branch `pr/<name>` and prints the link. The file holds the description in ADR language. It is pasted into the pull request and is not kept in the repository.

Plain Git half: the branch is pushed and merged by hand. With no host there is no pull request to hold the description, which is an open point for teams off GitHub.

## 3b. Pull requests merge themselves

`.github/workflows/p8-merge.yml` merges a pull request from a `pr/` branch of the repository by rebase as soon as it is opened, then starts the trunk build. Nothing is tested on the pull request. A pull request from a fork is never merged this way. No person and no agent has to press a button.

Plain Git half: fetch the branch and fast-forward main.

## 4. Build the trunk on a runner

`.github/workflows/p8-build.yml` runs the same single command a developer runs, `p8b build`, on main only. It never runs for a pull request. While one build runs, later merges collapse into one waiting build, so the cost does not grow with the number of pull requests.

Plain Git half: run `p8b build` on the trunk anywhere, by hand or from any scheduler.

## 5. Read the board on a phone

Open the repository in the GitHub app and switch to the branch `p8-board`. The commit list is the activity log and the files are the cards.

## 6. Serve the site

After each build of the trunk the runner writes the read-only site of every project and pushes it as the branch `p8-site`, a single commit that is overwritten each time. Settings, Pages, deploy from a branch, `p8-site`, folder `/`. The address is then `https://<owner>.github.io/<repository>/`.

Plain Git half: the branch holds plain files. Check it out and open `index.html`, or point any static host at it.

## Other hosts

GitLab, Gitea and a bare Git server all take steps 3 and 5 as they are. Steps 1, 2 and 4 use that host's own settings and runner, or the hook alone.
