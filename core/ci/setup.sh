#!/bin/sh
# Make a machine ready to run `p8b build`. The same script serves a laptop and a GitHub runner.
# It installs nothing but what is missing, builds p8b, runs the core's own tests, and makes sure the board
# branch is present locally. It holds no build logic: the build itself is `p8b build` and nothing else.
set -eu
core="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$core/.." && pwd)"

# OCaml: through opam when opam is there (the runner), else whatever dune is on the path (apt on a laptop).
if command -v opam >/dev/null 2>&1; then
  opam install --yes --deps-only "$core"
  dune="opam exec -- dune"
else
  dune="dune"
fi
$dune build --root "$core" @install
$dune test --root "$core"

# The Python pack runs the project's tests with pytest.
python3 -c "import pytest" 2>/dev/null || python3 -m pip install --quiet pytest

# The book and the facts are rebuilt from the board branch. A fresh clone has it only on origin.
if [ -z "${P8_OFFLINE:-}" ] && git -C "$repo" remote get-url origin >/dev/null 2>&1; then
  git -C "$repo" fetch --quiet origin "+refs/heads/p8-board:refs/remotes/origin/p8-board" || echo "setup: no p8-board branch on origin"
fi
if ! git -C "$repo" rev-parse -q --verify refs/heads/p8-board >/dev/null \
   && git -C "$repo" rev-parse -q --verify refs/remotes/origin/p8-board >/dev/null; then
  git -C "$repo" update-ref refs/heads/p8-board refs/remotes/origin/p8-board
fi

bin="$core/_build/install/default/bin"
if [ -n "${GITHUB_PATH:-}" ]; then echo "$bin" >> "$GITHUB_PATH"; fi
echo "setup: p8b is at $bin/p8b. Put that folder on your PATH."
