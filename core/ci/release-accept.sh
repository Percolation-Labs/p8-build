# The half of a release that comes after its packages are published: trying them, saying how that went on the
# release itself, marking the release accepted, and only then moving brew to it. Read by release.sh, which
# gives it $repo, $here, $host_repo, $platforms and the helpers. It is never run alone.

# What `accept` leaves for `verdict` is one file for each platform, named as `platform` names it, holding the
# word accepted or one line that says what failed. The release run also writes that line before each earlier
# step, so a job that stops anywhere says where. No file means the acceptance never got that far.
accept() {
  src="$1"; dir="$2"; file="$dir/$(platform)"; log="$(mktemp)"
  mkdir -p "$dir"
  echo "core/ci/acceptance.sh was stopped before its end" > "$file"
  { if bash "$here/acceptance.sh" "$src" 2>&1; then echo 0 > "$log.rc"; else echo 1 > "$log.rc"; fi; } | tee "$log"
  if [ "$(cat "$log.rc")" = 0 ]; then echo accepted > "$file"; return 0; fi
  # An item that failed is named with what the user saw, and without its title, which says what should have
  # held. A host would read an @ as the name of a person.
  why="$(sed -n 's/^FAIL \([0-9]*\)\. [^:]*: */Item \1: /p' "$log" | cut -c1-240 | tr -d '@\r' | tr '\n' ' ' | sed 's/ *$//')"
  [ -n "$why" ] || why="it stopped before its end with: $(tail -1 "$log" | cut -c1-240 | tr -d '@\r')"
  echo "core/ci/acceptance.sh did not pass. $why" > "$file"
  return 1
}

# One job reads what every platform left and is the only one that writes the notes, so two platforms that
# finish together cannot undo each other's words. A failure after the mark is told and takes nothing back.
# A platform that was never tried is no refusal of the release, so when nothing ran and failed the words are that
# there is no verdict yet. The run is red all the same, because the release is not accepted (REL-19).
verdict() {
  v="$1"; dir="$2"; refusals=""; failed=""; jobs="$(mktemp)"
  if [ -z "$(ls "$dir" 2>/dev/null)" ] && marked "$v"; then echo "verdict: $v was accepted before, so nothing was tried again"; accepted "$v"; return 0; fi
  jobs_of "${GITHUB_RUN_ID:-none}" > "$jobs" 2>/dev/null || echo '{"jobs": []}' > "$jobs"
  for plat in $platforms; do
    why="$(cat "$dir/$plat" 2>/dev/null || python3 "$here/release_tries.py" why "$plat" < "$jobs")"
    [ "$why" != accepted ] || continue
    refusals="${refusals}NOT ACCEPTED on $plat: $why, so v$v is a pre-release.
"
    case "$why" in *"nothing was tried"*|*"did not run"*|*"never carried out"*) ;; *) failed=yes ;; esac
  done
  [ -n "$refusals" ] || { accepted "$v"; return 0; }
  printf '%s' "$refusals"
  ! marked "$v" || die "release $v was accepted before, and its mark stands. If it should not: git push origin :refs/tags/accepted/v$v"
  run=""; [ -z "${GITHUB_RUN_ID:-}" ] || run="The run that refused it: ${GITHUB_SERVER_URL:-https://github.com}/$host_repo/actions/runs/$GITHUB_RUN_ID"
  open=""
  if [ -z "$failed" ]; then
    next="$(python3 "$here/release_tries.py" again "$tries_allowed" < "$jobs")"
    open="No verdict yet on $v: no acceptance of it failed, and one was never carried out. What follows: ${next#*: }."
    echo "::warning::$open"
  fi
  { [ -z "$open" ] || echo "$open"; printf '%s' "$refusals"; brew_lags "$v" "$v is not accepted"; [ -z "$run" ] || echo "$run"; } | say_on_release "$v" --prerelease
  [ -n "$failed" ] || die "release $v has no verdict yet. brew and install.sh go on giving the one accepted before it."
  die "release $v is not accepted. brew and install.sh go on giving the one accepted before it."
}

# Every job of a release run, of all its tries, as the host tells it.
jobs_of() { [ "$1" != none ] && gh api "repos/$host_repo/actions/runs/$1/jobs?filter=all&per_page=100"; }

tries_allowed=4   # the tries one release run gets by itself, the first included

# A published release that nobody tried is tried again, only there where nothing was tried. The one release this can
# be is the version main names: an older one is overtaken. Git answers first, so most calls never ask the host, and
# release_tries.py decides from what the host lists. p8-release-again.yml calls this on a schedule.
again() {
  v="$(version)"
  tags="$(git -C "$repo" ls-remote --tags --refs origin 'refs/tags/v*')" || die "origin does not say which releases are published"
  newest="$(echo "$tags" | sed -n 's|^.*refs/tags/v\([0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
  [ "$newest" = "$v" ] || { echo "again: main is at $v and the newest published release is ${newest:-none}, so there is nothing to try"; return 0; }
  ! marked "$v" || { echo "again: $v is accepted"; return 0; }
  last="$(gh api "repos/$host_repo/actions/workflows/p8-release.yml/runs?branch=main&per_page=1" \
    --jq '.workflow_runs[] | "\(.id) \(.status) \(.conclusion) \(.head_sha)"')" || die "the host does not say how the release run went"
  read -r run state end sha <<EOF
$last
EOF
  [ "$state" = completed ] || { echo "again: the release run ${run:-of $v} is ${state:-not there}, so $v is left to it"; return 0; }
  # A run somebody cancelled looks the same job by job as one the host gave no runner. Only the run tells them apart.
  [ "$end" = failure ] || { echo "again: the release run $run ended as $end, so it is left as it is"; return 0; }
  git -C "$repo" fetch -q --no-tags origin "$sha" || die "origin does not give the commit $sha of the release run $run"
  [ "$(git -C "$repo" show "$sha:VERSION" | tr -d ' \n')" = "$v" ] || { echo "again: the last release run $run was not for $v"; return 0; }
  jobs="$(mktemp)"; jobs_of "$run" > "$jobs" || die "the host does not list the jobs of the release run $run"
  next="$(python3 "$here/release_tries.py" again "$tries_allowed" < "$jobs")"
  echo "again: $v, release run $run: ${next#*: }"
  # One job is asked for by its own id, with the job that waits for it. The host calls it cancelled, not failed.
  case "$next" in
    "try all:"*) gh api --silent -X POST "repos/$host_repo/actions/runs/$run/rerun-failed-jobs" ;;
    "try "*) job="${next%%:*}"; gh api --silent -X POST "repos/$host_repo/actions/jobs/${job#try }/rerun" ;;
  esac
}

# The newest version origin marks accepted. core/ci/install.sh asks the same question the same way.
newest_accepted() {
  marks="$(git -C "$repo" ls-remote --tags --refs origin 'refs/tags/accepted/v*')" || die "origin does not say which releases are accepted"
  echo "$marks" | sed -n 's|^.*refs/tags/accepted/v\([0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' | sort -t. -k1,1n -k2,2n -k3,3n | tail -1
}

# The mark comes first, because it is the fact and the rest follows from it. Every part can be carried out again.
# Brew follows the newest mark, so a release accepted late never takes brew back behind a newer accepted one.
accepted() {
  v="$1"; export P8_VERSION="$v"
  v="$(version)"
  export GIT_AUTHOR_NAME=p8 GIT_AUTHOR_EMAIL=p8@p8.local GIT_COMMITTER_NAME=p8 GIT_COMMITTER_EMAIL=p8@p8.local
  if ! marked "$v"; then
    git -C "$repo" fetch -q --no-tags origin "refs/tags/v$v" || die "origin has no tag v$v to accept"
    git -C "$repo" tag -f -a "accepted/v$v" -m "p8 $v is accepted on $platforms" 'FETCH_HEAD^{commit}' >/dev/null
    git -C "$repo" push --quiet origin "refs/tags/accepted/v$v"
  fi
  echo "accepted: origin marks $v as accepted, with the tag accepted/v$v"
  pre="--prerelease=false"; case "$v" in 0.0.*) pre="--prerelease" ;; esac
  say_on_release "$v" "$pre" < /dev/null
  newest="$(newest_accepted)"
  [ "$newest" = "$v" ] || { echo "accepted: the formula is left alone, because $newest is accepted and newer"; return 0; }
  sums="$(mktemp -d)"
  gh release download "v$v" --repo "$host_repo" --pattern SHA256SUMS --dir "$sums"
  deliver_formula "$v" "$sums"
}

# The version the formula on main names, which is the version brew installs today.
brew_version() {
  git -C "$repo" fetch -q origin main
  git -C "$repo" show FETCH_HEAD:Formula/p8.rb | sed -n 's/^  version "\([0-9.]*\)"$/\1/p'
}

# A release whose formula is not on main says so on itself, so its notes and the formula never disagree.
brew_lags() {
  brewv="$(brew_version)"
  [ "$brewv" = "$1" ] || echo "brew install p8 installs $brewv, not $1, because $2. Install $1 with --version $1 and the install.sh of this release."
}

# say_on_release <version> <how gh marks it>: what stands on stdin goes on top of the notes, in place of
# whatever was said there before about acceptance, brew and the run. With nothing on stdin those words are gone.
say_on_release() {
  words="$(cat)"; body="$(gh release view "v$1" --repo "$host_repo" --json body -q .body)"
  body="$(echo "$body" | sed -E -e 's/NOT ACCEPTED [^:]*: .*, so v[0-9.]+ is a pre-release\. ?//' \
    -e 's/brew install p8 installs [0-9.]+, not [0-9.]+, because .*the install\.sh of this release\. ?//' \
    -e '/^No verdict yet on /d' -e '/^The run that refused it: /d' | sed '/./,$!d')"
  gh release edit "v$1" --repo "$host_repo" "$2" --notes "${words:+$words

}$body" >/dev/null
  echo "notes: v$1 says ${words:-nothing against it}"
}

# Main moves only through the branch pr/release-<version>, for the runner as for anyone. A pull request is that
# branch and the decision in its last commit, so the branch is rebased on main and pushed there by the same
# rule a host's page would apply: by rebase, with no test and no person. The host's own pull request feature is
# not used, because a runner's token is not permitted to open one and the record needs no page. The branch is
# made in a folder of its own, so this folder stays where it is.
deliver_formula() {
  v="$1"; branch="pr/release-$v"; tree="$(mktemp -d)/main"
  git -C "$repo" fetch -q origin main
  base="$(git -C "$repo" rev-parse FETCH_HEAD)"
  git -C "$repo" worktree add -q --detach "$tree" "$base"
  formula "$2" "$tree/Formula/p8.rb"
  if git -C "$tree" diff --quiet; then how=already
  else
    git -C "$tree" commit -q -a -m "$(formula_decision "$v")"
    git -C "$tree" push --quiet --force origin "HEAD:refs/heads/$branch"
    if git -C "$tree" push --quiet origin HEAD:refs/heads/main; then how=now; else how=refused; fi
  fi
  git -C "$repo" worktree remove --force "$tree"
  case "$how" in
    already) echo "formula: main installs $v already" ;;
    # A push made with the runner's own token starts no workflow, so the trunk build is asked for, as p8-merge
    # asks for it. One build runs and at most one waits, so a second ask here costs nothing.
    now) echo "formula: $v is on main"; gh workflow run p8-build.yml --repo "$host_repo" --ref main -f batch=true ;;
    refused)
      # Work that landed in between is no refusal: the branch is made again on the new tip.
      git -C "$repo" fetch -q origin main
      if [ "$(git -C "$repo" rev-parse FETCH_HEAD)" != "$base" ]; then deliver_formula "$v" "$2"; return; fi
      echo "::warning::release $v is accepted, but main would not take the formula, so it waits on the branch $branch. Merge that branch into main by rebase, or allow this push: Settings, Branches, the rules on main."
      brew_lags "$v" "the branch $branch waits to be merged into main" | say_on_release "$v" "$pre" ;;
  esac
}

formula_decision() {
  echo "ci: brew installs p8 $1

The formula names release $1 and the sha256 of the tarball for each platform, as the release holds them.

Decision: brew installs p8 $1
## Context
Release $1 holds a package for every platform and its acceptance passed on each. Until the formula names it
and the sha256 of each tarball, brew install p8 gives the version the formula still names.
## Decision
Formula/p8.rb installs $1, with the sums from SHA256SUMS of the release.
## Consequences
brew upgrade p8 moves to $1. Nothing is built or tested by this change.
## Alternatives rejected
A direct push of main: the formula reaches main only as this branch, rebased on the tip."
}

# The command the instructions give a stranger, against the real host, with a home of its own. It can only be
# asked once the release is accepted, and what fails here is the way in, never the release.
front_door() {
  wanted="$(newest_accepted)"; home="$(mktemp -d)"
  curl -fsSL -o "$home/install.sh" "${P8_RELEASES:-https://github.com/$host_repo/releases}/download/v$1/install.sh"
  env -u P8_VERSION -u P8_PREFIX HOME="$home" sh "$home/install.sh" --prefix "$home/prefix" \
    || die "release $1 is accepted, but its install.sh with no version named stopped, as it says above"
  got="$(cat "$home/prefix/libexec/p8/VERSION")"
  [ "$got" = "$wanted" ] || die "release $1 is accepted, but its install.sh with no version named put $got in the prefix, not $wanted"
  echo "front door: an install with no version named gives $got"
}

# A commit's package tried on this machine before anyone installs it: packed from HEAD and summed into <out>, then
# carried out by acceptance.sh, or by the quick smoke.sh a push owes when the second word is smoke. Neither may
# find a p8 the machine had before, so every folder of PATH that holds p8 or p8b is left out for it.
try_here() {
  out="$1"; script="acceptance.sh"; [ "${2:-}" != smoke ] || script="smoke.sh"
  { pack "$out" && sums "$out"; } >/dev/null || die "HEAD could not be packed into $out"
  PATH="$(printf '%s' "$PATH" | tr ':' '\n' | while IFS= read -r d; do [ -x "$d/p8" ] || [ -x "$d/p8b" ] || echo "$d"; done | paste -sd: -)" \
    bash "$here/$script" "$out"
}
