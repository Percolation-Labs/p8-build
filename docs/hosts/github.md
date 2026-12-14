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

A message to the coordinator is a commit there as well. An agent on the phone, with a clone of its own, writes it with `p8 say steer --agent supervisor --to coordinator --text "..."`. If the coordinator listens with `p8b watch`, the commit list shows `<name> has your message` within half a minute. If that line does not come, nobody is listening yet, and the message is handed over when somebody does.

## 6. Serve the site

After each build of the trunk the runner writes the read-only site of every project and pushes it as the branch `p8-site`, a single commit that is overwritten each time. Settings, Pages, deploy from a branch, `p8-site`, folder `/`. The address is then `https://<owner>.github.io/<repository>/`.

Plain Git half: the branch holds plain files. Check it out and open `index.html`, or point any static host at it.

## 7. Release

Change the one line in the file `VERSION` on main. `.github/workflows/p8-release.yml` then builds `p8b` for macOS arm64 and Linux x86_64, packs each with the Python tool, the pack and the skills, pushes the tag `v<version>` and makes a release that holds the two tarballs, `install.sh` and `SHA256SUMS`. Then it installs the published package on each platform and carries out the acceptance. Only when every platform passed does it push the tag `accepted/v<version>`, write the new version and sums into `Formula/p8.rb`, and install once more with no version named, as a stranger would. The change to the formula is rebased on the tip of main as the branch `pr/release-<version>` and pushed to main with plain Git. The run opens no pull request. Nothing runs on a pull request, and nothing runs when origin already has the tag.

- Settings, Branches, the rules on `main`: let the workflow push to `main` if the formula should land by itself. If the rules refuse the push, the release is still out, its notes say which version brew installs, and the formula waits on `pr/release-<version>` until a person merges that branch by rebase.
- A version 0.0.x is published as a pre-release. `sh install.sh` with no version finds the newest accepted release by that tag, with plain Git, and names it. `--version <version>` installs another.
- A release that was not accepted stays published, its notes say what failed on which platform, and neither brew nor `install.sh` offers it. When the cause was outside the package, run the failed jobs again.
- When GitHub gave no runner for a platform, nothing was tried there, and the notes say "No verdict yet". `.github/workflows/p8-release-again.yml` looks every two hours and starts only that accept job again, until the run had four tries. It leaves a release alone whose acceptance ran and failed, that a newer version has overtaken, or whose run somebody cancelled. `core/ci/release.sh again` decides it.
- With Homebrew: `brew tap percolation-labs/p8 https://github.com/Percolation-Labs/p8-build`, then `brew install p8`.

Plain Git half: `core/ci/setup.sh`, then `core/ci/release.sh pack <out>` and `core/ci/release.sh sums <out>`, then `git tag v<version>`. Carry out `core/ci/acceptance.sh <out>` on each platform and, when it passes, `git tag accepted/v<version>`. Serve the folder `<out>` from anywhere. `core/ci/install.sh` reads it from the address in `P8_RELEASE_URL`, checks the sha256 and places it under `~/.local`.

## Other hosts

GitLab, Gitea and a bare Git server all take steps 3 and 5 as they are. Steps 1, 2 and 4 use that host's own settings and runner, or the hook alone.
