#!/bin/sh
# Install p8 on a machine with no Homebrew. Downloads the tarball for this machine from a release, checks its
# sha256 against the release's SHA256SUMS, and places it with the tarball's own core/ci/release.sh.
#
#   install.sh [--prefix DIR] [--version X.Y.Z]
#
# The prefix defaults to ~/.local, so the commands land in ~/.local/bin. With no --version the newest release
# is read from the host's list of releases, pre-releases and all, and named before anything is downloaded.
# Nothing is installed if the sum does not match.
#
# Three addresses can be moved, for a mirror or a trial: P8_RELEASES is the folder the downloads sit under,
# P8_RELEASE_INDEX is what names the newest release, P8_RELEASE_URL is a folder holding the tarballs directly.
#
# Fetch this script and check it before you run it. Never pipe it into a shell. <version> is the first release
# listed at https://github.com/Percolation-Labs/p8-build/releases:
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
index="${P8_RELEASE_INDEX:-https://api.github.com/repos/$repo/releases?per_page=1}"

# The host's own `latest` leaves out pre-releases and every p8 release so far is one, so an install that names
# no version asks the list of releases, which holds them newest first and needs no token. The version is said
# here, before the download, because from here on it is the one thing that decides what lands on the machine.
if [ -z "$version" ] && [ -z "${P8_RELEASE_URL:-}" ]; then
  version="$(curl -fsSL "$index" | tr ',' '\n' | sed -n 's/.*"tag_name"[^"]*"v*\([^"]*\)".*/\1/p' | head -1)"
  echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || {
    echo "install: $index named no release to install. Pass --version X.Y.Z, from the newest release at $releases." >&2
    exit 1; }
  echo "install: the newest release is $version"
fi
from="${P8_RELEASE_URL:-$releases/download/v$version}"

name="p8-$(uname -s | tr '[:upper:]' '[:lower:]')-$(uname -m).tar.gz"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

curl -fsSL -o "$tmp/SHA256SUMS" "$from/SHA256SUMS" || { echo "install: no release found at $from" >&2; exit 1; }
want="$(awk -v n="$name" '$2 == n { print $1 }' "$tmp/SHA256SUMS")"
[ -n "$want" ] || { echo "install: the release has no build for this machine ($name)" >&2; exit 1; }
curl -fsSL -o "$tmp/$name" "$from/$name"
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
echo "install: start a project with: p8 init . in an empty folder. Its board opens with the founding cards, in order: p8 board"
