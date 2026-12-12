#!/bin/sh
# Everything a release does, in one place. The release workflow, the Homebrew formula and core/ci/install.sh
# all call this script, so there is one way to pack p8 and one way to put it on a machine.
#
#   release.sh version                 the version being released: $P8_VERSION, else the file VERSION
#   release.sh platform                this machine as the tarballs name it, for example linux-x86_64
#   release.sh plan                    "version=<v>" and "go=true|false": false when origin already has the tag
#   release.sh pack <out>              pack the built p8b, the Python tool, the pack, the skills and the philosophy into <out>
#   release.sh sums <out>              write <out>/SHA256SUMS over the tarballs and install.sh
#   release.sh place <tree> <prefix> [<home>]   put an unpacked tarball on a machine
#   release.sh formula <out>           write the version and the sums of <out> into Formula/p8.rb
#   release.sh publish <out>           tag the commit, make the release on the host, deliver the formula
#   release.sh unaccepted <v> <plat> [<why>]   mark release v a pre-release, naming a platform it failed
#
# The plain Git half: `pack`, `sums` and `place` need Git and a shell and nothing else, and the formula reaches
# main as a branch rebased on its tip. Only `publish` talks to a host, through its `gh` command, and what it
# publishes is the files `pack` and `sums` wrote.
#
# A tarball mirrors the repository, because p8b finds its packs above its own folder and the pack finds the
# tool beside the core:   p8-<version>/core/bin/p8b  core/packs/  core/ci/  tools/  skills/  VERSION
# and p8 init gives a new project our philosophy from   p8-<version>/.p8/contracts/philosophy.md
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
host_repo="${GITHUB_REPOSITORY:-Percolation-Labs/p8-build}"

platforms="darwin-arm64 linux-x86_64"   # every platform a release holds, as `platform` names it from uname

die() { echo "release: $*" >&2; exit 1; }

version() {
  v="${P8_VERSION:-}"
  [ -n "$v" ] || { [ -f "$repo/VERSION" ] && v="$(tr -d ' \n' < "$repo/VERSION")"; } || true
  [ -n "$v" ] || die "no version. Write it in the file VERSION, for example 0.1.0, or set P8_VERSION."
  echo "$v" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "the version '$v' is not three numbers with dots"
  echo "$v"
}

platform() { echo "$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m)"; }

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# A version is released once. The tag on origin is the record that it was, so the question is put to Git.
plan() {
  v="$(version)"
  go=true
  if git -C "$repo" ls-remote --exit-code --tags origin "refs/tags/v$v" >/dev/null 2>&1; then go=false; fi
  echo "version=$v"
  echo "go=$go"
}

# The tool, the pack and the skills are taken from the commit, never from the folder, so nothing half built
# and nothing untracked is shipped. This script ships itself, because it is what places the tarball.
pack() {
  out="$1"; v="$(version)"
  p8b="$repo/core/_build/install/default/bin/p8b"
  [ -x "$p8b" ] || die "p8b is not built. Run core/ci/setup.sh first."
  mkdir -p "$out"
  out="$(cd "$out" && pwd)"
  work="$(mktemp -d)"
  tree="$work/p8-$v"
  mkdir -p "$tree/core/bin" "$tree/core/ci"
  git -C "$repo" archive HEAD tools skills core/packs .p8/contracts/philosophy.md | tar -x -C "$tree"
  cp "$p8b" "$tree/core/bin/p8b"
  # release.sh places the tarball, and the two workflow judges are what p8 check asks of an installed copy.
  cp "$here/release.sh" "$here/check-workflows.sh" "$here/workflow_contexts.py" "$tree/core/ci/"
  chmod 755 "$tree/core/bin/p8b" "$tree/core/ci/release.sh" "$tree/core/ci/check-workflows.sh"
  echo "$v" > "$tree/VERSION"
  name="p8-$(platform).tar.gz"
  tar -czf "$out/$name" -C "$work" "p8-$v"
  rm -rf "$work"
  echo "pack: $out/$name $(sha256 "$out/$name")"
}

sums() {
  out="$1"
  cp "$here/install.sh" "$out/install.sh"
  : > "$out/SHA256SUMS"
  for f in "$out"/p8-*.tar.gz "$out/install.sh"; do
    [ -f "$f" ] || die "nothing to sum in $out"
    echo "$(sha256 "$f")  $(basename "$f")" >> "$out/SHA256SUMS"
  done
  cat "$out/SHA256SUMS"
}

# <prefix>/libexec/p8 holds the tree, <prefix>/bin holds the two commands. <home> is the address the launcher
# calls the tree by. Homebrew gives one that stays the same across upgrades, because `p8 guard` writes the
# address of the tool into a Git hook of every project.
place() {
  tree="$(cd "$1" && pwd)"; prefix="$2"; dest="$prefix/libexec/p8"; home="${3:-$dest}"
  [ -x "$tree/core/bin/p8b" ] && [ -f "$tree/tools/p8.py" ] && [ -d "$tree/skills" ] && [ -f "$tree/.p8/contracts/philosophy.md" ] \
    || die "$tree is not an unpacked p8 tarball"
  mkdir -p "$prefix/bin" "$prefix/libexec"
  rm -rf "$dest"
  mkdir "$dest"
  cp -R "$tree"/core "$tree"/tools "$tree"/skills "$tree"/.p8 "$tree"/VERSION "$dest"/
  printf '#!/bin/sh\nexec python3 "%s/tools/p8.py" "$@"\n' "$home" > "$prefix/bin/p8"
  chmod 755 "$prefix/bin/p8"
  ln -sf ../libexec/p8/core/bin/p8b "$prefix/bin/p8b"
  echo "place: p8 $(cat "$dest/VERSION") is in $prefix/bin (p8 and p8b)"
  # What a healthy project needs from the machine. Said here once, for every way of installing.
  command -v git >/dev/null 2>&1 || echo "place: git is missing. p8 keeps everything in Git."
  if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; then
    echo "place: python3 on your PATH must be 3.10 or newer. p8 runs with the python3 it finds there."
  elif ! python3 -c 'import pytest' 2>/dev/null; then
    echo "place: pytest is missing from the python3 on your PATH. p8b build runs a project's tests with it."
  fi
}

# The formula keeps its version on one line and each sum on a line that ends with the platform's name.
formula() {
  out="$1"; v="$(version)"; f="$repo/Formula/p8.rb"
  [ -f "$out/SHA256SUMS" ] || die "no $out/SHA256SUMS. Run: release.sh sums $out"
  cp "$f" "$f.new"
  for plat in $platforms; do
    sum="$(awk -v n="p8-$plat.tar.gz" '$2 == n { print $1 }' "$out/SHA256SUMS")"
    [ -n "$sum" ] || die "no tarball for $plat in $out/SHA256SUMS"
    sed "/# $plat\$/ s/sha256 \"[0-9a-f]*\"/sha256 \"$sum\"/" "$f.new" > "$f.tmp" && mv "$f.tmp" "$f.new"
  done
  sed "s/^  version \"[0-9.]*\"\$/  version \"$v\"/" "$f.new" > "$f.tmp" && mv "$f.tmp" "$f" && rm -f "$f.new"
  grep -q "version \"$v\"" "$f" || die "Formula/p8.rb has no version line to write to"
  echo "formula: Formula/p8.rb installs $v"
}

# The version the formula on main names, which is the version brew installs today.
brew_version() {
  git -C "$repo" fetch -q origin main
  git -C "$repo" show FETCH_HEAD:Formula/p8.rb | sed -n 's/^  version "\([0-9.]*\)"$/\1/p'
}

# A release whose formula is not on main must say so on itself, or its own notes promise a version that brew
# will not install.
says_brew_lags() {
  v="$1"; why="$2"; tag="v$v"; brewv="$(brew_version)"
  body="$(gh release view "$tag" --repo "$host_repo" --json body -q .body)"
  gh release edit "$tag" --repo "$host_repo" \
    --notes "brew install p8 installs $brewv, not $v, because $why. Install $v with the install.sh of this release. $body"
  echo "publish: the notes of $tag say that brew installs $brewv, not $v"
}

# Main moves only through the branch pr/release-<version>, for the runner as for anyone. A pull request is that
# branch and the decision in its last commit, so the branch is rebased on main and pushed there by the same
# rule a host's page would apply: by rebase, with no test and no person. The host's own pull request feature is
# not used, because a runner's token is not permitted to open one and the record needs no page.
deliver_formula() {
  v="$1"; branch="pr/release-$v"
  if git -C "$repo" diff --quiet -- Formula/p8.rb; then echo "publish: the formula already installs $v"; return 0; fi
  written="$(mktemp)"; cp "$repo/Formula/p8.rb" "$written"
  git -C "$repo" fetch -q origin main
  git -C "$repo" checkout -q -B "$branch" FETCH_HEAD        # the rebase: the one change sits on the tip of main
  cp "$written" "$repo/Formula/p8.rb"; rm -f "$written"
  git -C "$repo" add Formula/p8.rb
  git -C "$repo" commit -q -m "ci: brew installs p8 $v

The formula names release $v and the sha256 of the tarball for each platform, as the release run wrote them.

Decision: brew installs p8 $v
## Context
Release $v was published and holds a package for every platform. Until the formula names it and the sha256 of
each tarball, brew install p8 gives the version the formula still names.
## Decision
Formula/p8.rb installs $v, with the sums from SHA256SUMS of the release.
## Consequences
brew upgrade p8 moves to $v. Nothing is built or tested by this change.
## Alternatives rejected
A direct push of main: the formula reaches main only as this branch, rebased on the tip."
  git -C "$repo" push --quiet --force origin "refs/heads/$branch:refs/heads/$branch"
  # The release is out by now. A main this push may not move leaves the formula on the branch, and the run
  # stays green and says which branch waits.
  if ! git -C "$repo" push --quiet origin "refs/heads/$branch:refs/heads/main"; then
    echo "::warning::publish: release $v is out, but main would not take the formula, so it waits on the branch $branch. Merge that branch into main by rebase, or allow this push: Settings, Branches, the rules on main."
    says_brew_lags "$v" "the branch $branch waits to be merged into main"
    return 0
  fi
  echo "publish: the formula for $v is on main"
  # A push made with the runner's own token starts no workflow, so the trunk build is asked for, as p8-merge
  # asks for it. One build runs and at most one waits, so a second ask here costs nothing.
  gh workflow run p8-build.yml --repo "$host_repo" --ref main
}

publish() {
  out="$1"; v="$(version)"; tag="v$v"
  export GIT_AUTHOR_NAME=p8 GIT_AUTHOR_EMAIL=p8@p8.local GIT_COMMITTER_NAME=p8 GIT_COMMITTER_EMAIL=p8@p8.local
  # A pre-release (0.0.x) goes out with the platforms that built and says which are missing, so the acceptance
  # can run on one while the other is repaired. From 0.1.0 a release with a platform missing is not published.
  missing=""
  for plat in $platforms; do [ -f "$out/p8-$plat.tar.gz" ] || missing="$missing $plat"; done
  case "$v" in 0.0.*) ;; *) [ -z "$missing" ] || die "no tarball for$missing. Release $v is not published." ;; esac
  # Nothing is ever published quietly: a platform with no package is named on the release itself, below.
  sums "$out"
  if ! git -C "$repo" ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1; then
    git -C "$repo" tag -a "$tag" -m "p8 $v" HEAD
    git -C "$repo" push --quiet origin "refs/tags/$tag"
  fi
  set -- "$out"/p8-*.tar.gz "$out/SHA256SUMS" "$out/install.sh"
  if gh release view "$tag" --repo "$host_repo" >/dev/null 2>&1; then
    gh release upload "$tag" "$@" --repo "$host_repo" --clobber
  else
    # Versions 0.0.x are pre-releases: published so the acceptance can run against the real download.
    pre=""; case "$v" in 0.0.*) pre="--prerelease" ;; esac
    gh release create "$tag" "$@" --repo "$host_repo" --verify-tag --title "p8 $v" $pre \
      --notes "Install: brew tap percolation-labs/p8 https://github.com/$host_repo && brew install p8. Without Homebrew: see core/ci/install.sh."
  fi
  echo "publish: release $tag is out${missing:+, with no build for$missing}"
  for plat in $missing; do unaccepted "$v" "$plat" "no package was built for it"; done
  # The formula names a release only when every platform is in it, so brew never offers half a release. The
  # release says on itself which version brew installs instead, so its notes and the formula agree.
  [ -z "$missing" ] || { says_brew_lags "$v" "this release holds no package for$missing"; return 0; }
  formula "$out"
  deliver_formula "$v"
}

# A release is accepted only when core/ci/acceptance.sh passed against its own published package on every
# platform it holds. One that did not is a pre-release again, and its notes say which platform failed.
unaccepted() {
  v="$1"; plat="$2"; why="${3:-core/ci/acceptance.sh did not pass against its $plat package}"; tag="v$v"
  body="$(gh release view "$tag" --repo "$host_repo" --json body -q .body)"
  case "$body" in "NOT ACCEPTED on $plat"*) echo "unaccepted: $tag already says so about $plat"; return 0 ;; esac
  gh release edit "$tag" --repo "$host_repo" --prerelease --notes "NOT ACCEPTED on $plat: $why, so $tag is a pre-release. $body"
  echo "unaccepted: $tag is a pre-release, because $why ($plat)"
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  version|platform|plan) "$cmd" ;;
  pack|sums|formula|publish) [ $# -eq 1 ] || die "usage: release.sh $cmd <out>"; "$cmd" "$1" ;;
  unaccepted) [ $# -ge 2 ] || die "usage: release.sh unaccepted <version> <platform> [<why>]"; unaccepted "$@" ;;
  place) [ $# -ge 2 ] || die "usage: release.sh place <tree> <prefix> [<home>]"; place "$@" ;;
  *) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
