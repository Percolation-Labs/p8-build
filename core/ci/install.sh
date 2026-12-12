#!/bin/sh
# Install p8 on a machine with no Homebrew. Downloads the tarball for this machine from a release, checks its
# sha256 against the release's SHA256SUMS, and places it with the tarball's own core/ci/release.sh.
#
#   install.sh [--prefix DIR] [--version X.Y.Z]
#
# The prefix defaults to ~/.local, so the commands land in ~/.local/bin. The version defaults to the latest
# release. Nothing is installed if the sum does not match.
#
# Fetch this script and check it before you run it. Never pipe it into a shell:
#   curl -fsSLO https://github.com/Percolation-Labs/p8-build/releases/latest/download/install.sh
#   curl -fsSLO https://github.com/Percolation-Labs/p8-build/releases/latest/download/SHA256SUMS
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

releases="https://github.com/Percolation-Labs/p8-build/releases"
if [ -n "$version" ]; then from="$releases/download/v$version"; else from="$releases/latest/download"; fi
from="${P8_RELEASE_URL:-$from}"   # a folder that holds the tarballs and SHA256SUMS, for a mirror or a trial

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
echo "install: start a project with: p8 init . in an empty folder. Its board opens with the six founding cards: p8 board"
