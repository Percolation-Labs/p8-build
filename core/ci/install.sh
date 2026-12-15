#!/bin/sh
# Install p8 on a machine with no Homebrew. Downloads the tarball for this machine from a release, checks its
# sha256 against the release's SHA256SUMS, and places it with the tarball's own core/ci/release.sh.
#
#   install.sh [--prefix DIR] [--version X.Y.Z]
#
# The prefix defaults to ~/.local, so the commands land in ~/.local/bin. With no --version the newest release
# that its own acceptance passed is installed, and named before anything is downloaded. A release that was
# refused, or is still being tried, is installed only when --version names it. Nothing is installed if the sum
# does not match.
#
# Three addresses can be moved, for a mirror or a trial: P8_RELEASES is the folder the downloads sit under,
# P8_RELEASE_REPO is the Git repository whose tags accepted/v<version> name the accepted releases, and
# P8_RELEASE_URL is a folder holding the tarballs directly.
#
# Fetch this script and check it before you run it. Never pipe it into a shell. <version> is the last line of
#   git ls-remote --tags --refs --sort=v:refname https://github.com/Percolation-Labs/p8-build 'accepted/v*'
#   r=https://github.com/Percolation-Labs/p8-build/releases/download/v<version>
#   curl -fsSLO "$r/install.sh" && curl -fsSLO "$r/SHA256SUMS"
#   grep ' install.sh$' SHA256SUMS | shasum -a 256 -c -
#   sh install.sh
set -eu
prefix="${P8_PREFIX:-$HOME/.local}"
version="${P8_VERSION:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --prefix) prefix="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    *) echo "usage: install.sh [--prefix DIR] [--version X.Y.Z]" >&2; exit 2 ;;
  esac
done

repo="Percolation-Labs/p8-build"
releases="${P8_RELEASES:-https://github.com/$repo/releases}"
marks="${P8_RELEASE_REPO:-https://github.com/$repo}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

stop() { echo "install: $1 Nothing was installed." >&2; exit 1; }

# The release run pushes the tag accepted/v<version> once the acceptance passed on every platform. The tags are
# read with Git, which p8 needs anyway: the host's API refuses an address that asked too often, and people
# behind one office address or on a shared build machine ask as one. A refusal may pass, so Git is asked again.
newest_accepted() {
  command -v git >/dev/null 2>&1 \
    || stop "git is not on your PATH. p8 needs it, and it reads which release was accepted. Install git, or pass --version X.Y.Z."
  for pause in 1 4 0; do
    if GIT_TERMINAL_PROMPT=0 git ls-remote --tags --refs "$marks" 'refs/tags/accepted/v*' > "$tmp/marks" 2> "$tmp/why"; then
      version="$(sed -n 's|^.*refs/tags/accepted/v\([0-9]*\.[0-9]*\.[0-9]*\)$|\1|p' "$tmp/marks" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
      [ -n "$version" ] || stop "$marks marks no release as accepted. Pass --version X.Y.Z to choose one from $releases."
      return 0
    fi
    sleep "$pause"
  done
  cat "$tmp/why" >&2
  stop "git could not read from $marks which release was accepted, in three tries. Its own words are above. Try again later, or pass --version X.Y.Z, from $releases."
}

# The version is said before the download, because from here on it decides what lands on the machine.
if [ -z "$version" ] && [ -z "${P8_RELEASE_URL:-}" ]; then
  newest_accepted
  echo "install: the newest accepted release is $version"
fi
from="${P8_RELEASE_URL:-$releases/download/v$version}"

name="p8-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m).tar.gz"
curl -fsSL -o "$tmp/SHA256SUMS" "$from/SHA256SUMS" || stop "$from/SHA256SUMS could not be read. curl said why above."
want="$(awk -v n="$name" '$2 == n { print $1 }' "$tmp/SHA256SUMS")"
[ -n "$want" ] || stop "the release at $from has no build for this machine ($name)."
curl -fsSL -o "$tmp/$name" "$from/$name" || stop "$from/$name could not be read. curl said why above."
if command -v sha256sum >/dev/null 2>&1; then have="$(sha256sum "$tmp/$name" | cut -d' ' -f1)"
else have="$(shasum -a 256 "$tmp/$name" | cut -d' ' -f1)"; fi
if [ "$have" != "$want" ]; then
  echo "install: the sha256 of $name is $have but the release says $want. Nothing was installed." >&2
  exit 1
fi
echo "install: $name matches its sha256"

mkdir "$tmp/tree"
tar -xzf "$tmp/$name" -C "$tmp/tree"
tree="$(echo "$tmp"/tree/p8-*)"
mkdir -p "$prefix"
prefix="$(cd "$prefix" && pwd)"
sh "$tree/core/ci/release.sh" place "$tree" "$prefix"

case ":$PATH:" in
  *":$prefix/bin:"*) ;;
  *) echo "install: add $prefix/bin to your PATH" ;;
esac
echo "install: start a project with: p8 init . in an empty folder. Its board opens with the founding cards, in order: p8 status --cards"
