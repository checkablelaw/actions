# shellcheck shell=bash
# Sourced by the scripts of this check: how they write to the log and the summary of a run.

summary=${GITHUB_STEP_SUMMARY:-/dev/null}

# A value inside a workflow command, so that text from a Source can't start another one.
escape() { local text=${1//'%'/'%25'}; text=${text//$'\r'/'%0D'}; printf '%s' "${text//$'\n'/'%0A'}"; }

fail() {
  echo "::error title=Source check::$(escape "$1")"
  printf 'Failed. The log has the reason.\n' >> "$summary"
  exit 1
}

# Shows a file that can hold text from a Source. GitHub obeys `::command::` at the start of a line and `##[command]`
# anywhere in it, until it reads the word that stops this. Each time that's a word that nothing in the file can know.
muted() {
  local word
  word=$(cat /proc/sys/kernel/random/uuid)
  echo "::stop-commands::$word"
  cat "$1"
  # The closing line only counts at the start of a line.
  printf '\n::%s::\n' "$word"
}
