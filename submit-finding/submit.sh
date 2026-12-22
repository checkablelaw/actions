#!/usr/bin/env bash
# Logs one word: valid, received or the code of the refusal. Everything else check says may hold the private report or
# the receipt, so it stays out of the log.
set -uo pipefail

check="${SUBMIT_FINDING_CHECK:-$RUNNER_TEMP/check/bin/check}"

finish() {
  echo "$1"
  echo "result=$1" >>"$GITHUB_OUTPUT"
  exit "$2"
}

refused() {
  local code
  code="$(jq -r '.error // empty' <<<"$1" 2>/dev/null)"
  [[ "$code" =~ ^[a-z_]+$ ]] || code=not_run
  finish "$code" 1
}

# Exit code 0 is not enough: 'check --help' has it too, and a path can be '--help'.
says() {
  [[ "$(jq -r '.outcome // empty' <<<"$2" 2>/dev/null)" == "$1" ]] || finish not_run 1
}

# The token is set aside, so checking the form never has it.
token="${CHECK_TOKEN:-}"
unset CHECK_TOKEN

answer="$("$check" finding validate --json "$SUBMISSION" 2>/dev/null)" || refused "$answer"
says valid "$answer"
[[ -n "${CONFIRM:-}" ]] || finish valid 0

allowed="$(jq -r --arg event "$GITHUB_EVENT_NAME" \
  '$event == "workflow_dispatch" and .repository.fork == false and .repository.private == true' \
  "$GITHUB_EVENT_PATH" 2>/dev/null)"
[[ "$allowed" == true ]] || finish not_allowed_here 1

answer="$(CHECK_TOKEN="$token" "$check" finding submit --json "$SUBMISSION" "--confirm=$CONFIRM" 2>/dev/null)" ||
  refused "$answer"
says received "$answer"
finish received 0
