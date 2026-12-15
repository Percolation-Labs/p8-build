#!/bin/sh
# Make a machine ready to run `p8b build`. The same script serves a laptop and a GitHub runner.
# It installs nothing but what is missing, builds p8b, runs the core's own tests, and makes sure the board
# branch is present locally. It holds no build logic: the build itself is `p8b build` and nothing else.
set -eu
core="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$core/.." && pwd)"

# OCaml and pytest come from the system package manager when they are missing. That takes seconds,
# where building a compiler through opam takes minutes of paid runner time. opam is used only if it is
# already there and dune is not.
if ! command -v dune >/dev/null 2>&1 && ! command -v opam >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1; then
  sudo="" ; [ "$(id -u)" -eq 0 ] || sudo="sudo"
  # A connection that went dead is given up after 30 seconds and tried again. One took a whole build of the trunk.
  net="-o Acquire::Retries=3 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30"
  $sudo apt-get $net update -qq
  $sudo apt-get $net install -y -qq --no-install-recommends ocaml-nox ocaml-dune ocaml-findlib libyojson-ocaml-dev python3-pytest
fi
if command -v dune >/dev/null 2>&1; then
  dune="dune"
else
  opam install --yes --deps-only "$core"
  dune="opam exec -- dune"
fi
$dune build --root "$core" @install
$dune test --root "$core"

# The Python pack runs the project's tests with pytest.
python3 -c "import pytest" 2>/dev/null || python3 -m pip install --quiet pytest || python3 -m pip install --quiet --break-system-packages pytest

# The site reads the board branch, and the trunk stage checks every object of the board and
# the signal. A fresh clone has them only on origin. Each is fetched as a pattern that matches its one branch, so a
# branch origin lacks is no error.
if [ -z "${P8_OFFLINE:-}" ] && git -C "$repo" remote get-url origin >/dev/null 2>&1; then
  git -C "$repo" fetch --quiet origin "+refs/heads/p8-board*:refs/remotes/origin/p8-board*" \
    "+refs/heads/p8-now*:refs/remotes/origin/p8-now*" || echo "setup: could not fetch the board and the signal from origin"
fi
if ! git -C "$repo" rev-parse -q --verify refs/heads/p8-board >/dev/null \
   && git -C "$repo" rev-parse -q --verify refs/remotes/origin/p8-board >/dev/null; then
  git -C "$repo" update-ref refs/heads/p8-board refs/remotes/origin/p8-board
fi

bin="$core/_build/install/default/bin"
if [ -n "${GITHUB_PATH:-}" ]; then echo "$bin" >> "$GITHUB_PATH"; fi
echo "setup: p8b is at $bin/p8b. Put that folder on your PATH."
