#!/bin/bash
# get.sh <new folder>: puts commit $COMMIT of $REPOSITORY there, with $TOKEN when the repository is private.
# Instead of actions/checkout, because that prints the commit's message, and GitHub obeys a command in it.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=source-check/say.sh
. "$here/say.sh"
log=$(mktemp)
trap 'rm -f "$log"' EXIT

get() {
  git init -q "$1" && cd "$1" || return
  # Files kept with Git LFS stay as they are in the commit, and the check reads those bytes.
  export GIT_LFS_SKIP_SMUDGE=1
  # In the environment, so that it's in no file and in no list of processes.
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraheader \
    GIT_CONFIG_VALUE_0="Authorization: basic $(printf 'x-access-token:%s' "$TOKEN" | base64 -w 0)" \
    git fetch -q --no-tags --depth 1 "${GITHUB_SERVER_URL:-https://github.com}/$REPOSITORY" "$COMMIT" &&
    git checkout -q --detach "$COMMIT"
}
if ! (get "$1") > "$log" 2>&1; then
  muted "$log"
  fail "GitHub didn't give commit $COMMIT of this Source"
fi
