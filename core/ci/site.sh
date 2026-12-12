#!/bin/sh
# After a build of the trunk: write the read-only site of every project in the repository and publish it as the
# branch p8-site. The branch is always one commit with no parent, pushed over itself, so it never grows. Any static
# host can serve it. On GitHub, Pages serves this branch. Nothing here is needed to build or to work.
set -eu
repo="$(git rev-parse --show-toplevel)"
out="$(mktemp -d)"
first=""
links=""
for schematic in $(git -C "$repo" ls-files | grep -E '(^|/)\.p8/schematic\.json$'); do
  dir="$(dirname "$(dirname "$schematic")")"
  name="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["name"])' "$repo/$schematic")"
  (cd "$repo/$dir" && P8_OFFLINE=1 P8_NO_RECORD=1 p8b site --site-dir "$out/$name" >/dev/null)
  [ -n "$first" ] || first="$name"
  links="$links<li><a href=\"$name/\">$name</a></li>"
done
cat > "$out/index.html" <<PAGE
<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>P8 Build</title><meta http-equiv="refresh" content="0; url=$first/">
<body style="font: 16px system-ui; margin: 2rem"><p>Projects in this repository</p><ul>$links</ul>
PAGE
touch "$out/.nojekyll"

export GIT_INDEX_FILE="$out.index" GIT_AUTHOR_NAME=p8 GIT_AUTHOR_EMAIL=p8@p8.local GIT_COMMITTER_NAME=p8 GIT_COMMITTER_EMAIL=p8@p8.local
git -C "$repo" --work-tree="$out" add -A -f .
tree="$(git -C "$repo" write-tree)"
commit="$(git -C "$repo" commit-tree "$tree" -m "site: every project as it stood at $(git -C "$repo" rev-parse --short HEAD)")"
rm -f "$GIT_INDEX_FILE"
git -C "$repo" update-ref refs/heads/p8-site "$commit"
git -C "$repo" push --quiet --force origin refs/heads/p8-site:refs/heads/p8-site
echo "site: published $(echo "$links" | grep -o '<li>' | wc -l | tr -d ' ') projects on p8-site"
