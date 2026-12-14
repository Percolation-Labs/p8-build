#!/bin/sh
# Everything a release does, in one place. The release workflow, the Homebrew formula and core/ci/install.sh
# all call this script, so there is one way to pack p8 and one way to put it on a machine.
#
#   release.sh version                 the version being released: $P8_VERSION, else the file VERSION
#   release.sh platform                this machine as the tarballs name it, for example linux-x86_64
#   release.sh plan                    "version=<v>", "go=true|false": false when origin already has the tag,
#                                      and "accepted=true|false": true when origin marks it accepted
#   release.sh pack <out>              pack the built p8b, the Python tool, the pack, the skills and the philosophy into <out>
#   release.sh sums <out>              write <out>/SHA256SUMS over the tarballs and install.sh
#   release.sh place <tree> <prefix> [<home>]   put an unpacked tarball on a machine
#   release.sh formula <out> [<file>]  write the version and the sums of <out> into Formula/p8.rb
#   release.sh publish <out>           tag the commit and make the release on the host, not accepted yet
#   release.sh accept <source> <dir>   carry out core/ci/acceptance.sh here, and write into <dir> how it went
#   release.sh verdict <v> <dir>       accept release v if <dir> says so for every platform, else say what failed
#   release.sh again                   try the acceptance of the newest release again if nobody tried it and nothing failed
#   release.sh accepted <v>            mark release v accepted on origin, clear its notes, deliver the formula
#   release.sh front-door <v>          install with no version named, as a stranger, with the install.sh of v
#   release.sh try <out> [smoke]       pack HEAD into <out> and carry out acceptance.sh against it here, or smoke.sh
#
# The order is publish, accept on every platform, then accepted. The mark is the tag accepted/v<version> on
# origin, plain Git that core/ci/install.sh reads, and brew follows it, so neither gives a release before its
# acceptance passed. Take a mark back with: git push origin :refs/tags/accepted/v<version>
#
# The plain Git half: `pack`, `sums` and `place` need Git and a shell and nothing else, the mark is a tag, and
# the formula reaches main as a branch rebased on its tip. Only what is on the release's own page goes through
# the host's `gh` command. The commands from `accept` on are in release-accept.sh, which no package carries.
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
  if marked "$v"; then echo "accepted=true"; else echo "accepted=false"; fi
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
  loose="$(git -C "$repo" status --porcelain -- tools skills core .p8/contracts/philosophy.md | cut -c4-)"
  [ -z "$loose" ] || echo "pack: the package holds these as HEAD has them, without your uncommitted changes:" $loose >&2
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
  out="$1"; v="$(version)"; f="${2:-$repo/Formula/p8.rb}"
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

publish() {
  out="$1"; v="$(version)"; tag="v$v"
  export GIT_AUTHOR_NAME=p8 GIT_AUTHOR_EMAIL=p8@p8.local GIT_COMMITTER_NAME=p8 GIT_COMMITTER_EMAIL=p8@p8.local
  # A pre-release (0.0.x) goes out with the platforms that built and says which are missing, so the acceptance
  # can run on one while the other is repaired. From 0.1.0 a release with a platform missing is not published.
  missing=""
  for plat in $platforms; do [ -f "$out/p8-$plat.tar.gz" ] || missing="$missing $plat"; done
  case "$v" in 0.0.*) ;; *) [ -z "$missing" ] || die "no tarball for$missing. Release $v is not published." ;; esac
  # What was accepted is what people install, so its packages are never written over.
  ! marked "$v" || die "release $v is accepted already. Its packages stay as they were accepted."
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
    # Every release starts as a pre-release, so the acceptance can run against the real download.
    gh release create "$tag" "$@" --repo "$host_repo" --verify-tag --title "p8 $v" --prerelease \
      --notes "Install: brew tap percolation-labs/p8 https://github.com/$host_repo && brew install p8. Without Homebrew: see core/ci/install.sh."
  fi
  echo "publish: release $tag is out${missing:+, with no build for$missing}"
  { echo "NOT ACCEPTED yet: its acceptance has not passed on every platform, so $tag is a pre-release."
    for plat in $missing; do echo "NOT ACCEPTED on $plat: no package was built for it, so $tag is a pre-release."; done
    brew_lags "$v" "$v is not accepted yet"; } | say_on_release "$v" --prerelease
}

# Is this version marked accepted on origin? An origin that does not answer is no answer, so it stops the run.
marked() {
  found="$(git -C "$repo" ls-remote --tags --refs origin "refs/tags/accepted/v$1")" || die "origin does not say which releases are accepted"
  [ -n "$found" ]
}

[ ! -f "$here/release-accept.sh" ] || . "$here/release-accept.sh"
cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  version|platform|plan|again) "$cmd" ;;
  formula) [ $# -ge 1 ] || die "usage: release.sh formula <out> [<file>]"; formula "$@" ;;
  accept|verdict) [ $# -eq 2 ] || die "usage: release.sh accept <source> <dir> | verdict <version> <dir>"; "$cmd" "$@" ;;
  accepted) [ $# -eq 1 ] || die "usage: release.sh accepted <version>"; accepted "$1" ;;
  front-door) [ $# -eq 1 ] || die "usage: release.sh front-door <version>"; front_door "$1" ;;
  try) [ $# -ge 1 ] || die "usage: release.sh try <out> [smoke]"; try_here "$@" ;;
  pack|sums|publish) [ $# -eq 1 ] || die "usage: release.sh $cmd <out>"; "$cmd" "$1" ;;
  place) [ $# -ge 2 ] || die "usage: release.sh place <tree> <prefix> [<home>]"; place "$@" ;;
  *) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
