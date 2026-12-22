#!/usr/bin/env bash
# Runs submit.sh against the stand-in intake of checkablelaw/cli. Needs CHECK (the check binary) and CLI (a checkout of
# checkablelaw/cli at the commit action.yml installs).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
intake="$CLI/crates/checkable-cli/tests/intake"
example="$intake/finding-submission.example.json"
print=sha256:824ffd182cd2567b7c66b25a4c7a59214dec5d0a14c0aa0dfbe220e846d49f96
work="$(mktemp -d)"

python3 "$intake/server.py" >"$work/url" &
server=$!
trap 'kill "$server"; rm -rf "$work"' EXIT
until [[ -s "$work/url" ]]; do sleep 0.1; done
url="$(cat "$work/url")"

# Stands between submit.sh and check: validation must not see the token, and what check writes to stderr must stay hidden.
cat >"$work/check" <<'EOF'
#!/usr/bin/env bash
echo "a private line" >&2
[[ "$2" != validate || -z "${CHECK_TOKEN+set}" ]] || exit 1
exec "$CHECK" "$@"
EOF
chmod +x "$work/check"
export CHECK

event() { echo "{\"repository\":{\"fork\":$1,\"private\":$2}}" >"$work/event-$1-$2.json"; }
event false true
event true true
event false false

# case <name> <expected log> <expected held> <event name> <fork>-<private> <file> <confirm> <token>
case_() {
  local log status=0 held
  log="$(GITHUB_EVENT_NAME="$4" GITHUB_EVENT_PATH="$work/event-$5.json" GITHUB_OUTPUT="$work/output" \
    SUBMIT_FINDING_CHECK="$work/check" CHECK_API_URL="$url" SUBMISSION="$6" CONFIRM="$7" CHECK_TOKEN="$8" "$here/submit.sh" 2>&1)" || status=$?
  held="$(curl -s "$url/state" | jq .held)"
  local want=1
  [[ "$2" == valid || "$2" == received ]] && want=0
  if [[ "$log" != "$2" || "$held" != "$3" || "$status" != "$want" ]]; then
    echo "FAIL $1: logged '$log', exit $status, $held held"
    exit 1
  fi
  echo "ok   $1: $log, $held held"
}

sed 's/"fictional": true/"fictional": false/' "$example" >"$work/real.json"

case_ "a pull request validates" valid 0 pull_request false-true "$example" "" ""
case_ "an invalid file is refused" invalid_submission 0 pull_request false-true "$work/real.json" "" ""
case_ "a missing file is refused" not_run 0 pull_request false-true "$work/none.json" "" ""
case_ "an option as the path is not valid" not_run 0 pull_request false-true --help "" ""
case_ "an option as the path is not received" not_run 0 workflow_dispatch false-true --help "$print" ada-token
case_ "a pull request never submits" not_allowed_here 0 pull_request false-true "$example" "$print" ada-token
case_ "a fork never submits" not_allowed_here 0 workflow_dispatch true-true "$example" "$print" ada-token
case_ "a public repository never submits" not_allowed_here 0 workflow_dispatch false-false "$example" "$print" ada-token
case_ "a run by hand without a fingerprint only validates" valid 0 workflow_dispatch false-true "$example" "" ada-token
case_ "another fingerprint is refused" confirmation_mismatch 0 workflow_dispatch false-true "$example" "${print%6}7" ada-token
case_ "an unknown token is refused" unauthenticated 0 workflow_dispatch false-true "$example" "$print" nobody
case_ "a confirmed run by hand submits" received 1 workflow_dispatch false-true "$example" "$print" ada-token

receipt() { CHECK_API_URL="$url" CHECK_TOKEN=ada-token "$CHECK" finding submit --json "$example" "--confirm=$print"; }
before="$(receipt)"
case_ "a second run holds no second report" received 1 workflow_dispatch false-true "$example" "$print" ada-token
[[ "$(receipt)" == "$before" && "$(curl -s "$url/state" | jq .held)" == 1 ]]
echo "ok   the command gets the receipt of the report the workflow sent"

if grep -qE '01test|ada-token|Article' "$work/output"; then
  echo "FAIL the step's output holds something private"
  exit 1
fi
echo "ok   the step's output holds result codes only"
