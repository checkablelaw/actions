#!/bin/bash
# core.sh <folder of the Source> <its commit> [<folder with the approved cores>]
# Prints version= and commit= of the source-core that Source.lock names, when that core is approved.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=source-check/say.sh
. "$here/say.sh"
approved=${3:-$here/cores}

lock=$(mktemp)
trap 'rm -f "$lock"' EXIT
[[ $(git -C "$1" ls-tree "$2" -- Source.lock) == 100644\ blob\ * ]] || fail "The commit has no file Source.lock in its root"
git -C "$1" cat-file blob "$2:Source.lock" > "$lock"

# The whole file has to match, so that the program a maker runs is of the same release as the core built here.
for known in "$approved"/*.lock; do
  if cmp -s "$known" "$lock"; then
    # A release writes these lines in one spelling, and this file is our own copy of it.
    sed -nE 's/^(version|commit) = "([0-9a-z.-]+)"$/\1=\2/p' "$known"
    exit 0
  fi
done
fail "Source.lock isn't the one of an approved source-core. Run 'check source update --from <release>' with one of: $(
  find "$approved" -name '*.lock' -printf '%f\n' | sed 's/\.lock$//' | sort | paste -sd ' ')"
