#!/bin/bash
# check.sh <check> <release> <folder of the Source> <its commit> <folder for the result> [programs]
# Builds every package of one commit of a Source with `check source`, and writes one file with the result.
# <release> has Source.lock and the binary of the source-core that it names, as a release of source-core does.
# `programs` also accepts readers that are programs. The workflow doesn't give it: `check source build` compiles a reader
# in Rust with the rights of this script, and a build.rs in it is the maker's code.
# Needs sudo without a password.
set -euo pipefail

export PATH=/usr/sbin:/usr/bin:/sbin:/bin
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=source-check/say.sh
. "$here/say.sh"
check=$(realpath "$1") release=$(realpath "$2") source=$(realpath "$3") commit=$4 results=$(realpath "$5")
shift 5
programs=''
for word; do
  case $word in
    # `check source build` needs cargo for a reader in Rust. Last, so that nothing there stands in for a system tool.
    programs) programs=yes PATH=$PATH:$HOME/.cargo/bin ;;
    *) echo "unknown word: $word" >&2; exit 2 ;;
  esac
done
core=$(sed -n 's/^commit = "\([0-9a-f]\{40\}\)"$/\1/p' "$release/Source.lock")

# Outside /tmp and the home folder: a reader's program sees neither of those, and has to read this.
room=$(mktemp -d /var/tmp/source-check.XXXXXX)
chmod 755 "$room"
# What a tool says about a Source can hold its text, such as Git about a line in .gitattributes.
exec 2> "$room/errors"
# shellcheck disable=SC2329
finish() {
  [ ! -s "$room/errors" ] || muted "$room/errors"
  rm -rf "$room"
}
trap finish EXIT
[ -n "$core" ] || fail "The release has no commit in its Source.lock"
[ -z "$(ls -A "$results")" ] || fail "The folder for the result isn't empty"

[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ] || fail "The checked out files aren't those of commit $commit"
[ -z "$(git -C "$source" status --porcelain --ignored)" ] || fail "The checked out files differ from commit $commit"

# Git also calls a checkout clean when an attribute changed the bytes, and a link can lead out of the commit.
paths=() blobs=()
while IFS= read -r -d '' entry; do
  path=${entry#*$'\t'}
  read -r mode _ blob <<< "${entry%%$'\t'*}"
  [[ $path != *[[:cntrl:]]* ]] || fail "A file name holds a control character"
  [[ $mode == 100644 || $mode == 100755 ]] || fail "$path isn't a regular file"
  paths+=("$path") blobs+=("$blob")
done < <(git -C "$source" ls-tree -r -z "$commit")
printf '%s\n' "${paths[@]}" | iconv -f UTF-8 -t UTF-8 > /dev/null || fail "A file name isn't UTF-8"
# With ./ before it, a name that starts with a quote is a name and not a quoted one.
mapfile -t found < <(cd "$source" && printf './%s\n' "${paths[@]}" | git hash-object --no-filters --stdin-paths)
for at in "${!paths[@]}"; do
  [ "${found[$at]:-}" = "${blobs[$at]}" ] || fail "${paths[$at]} isn't the file in commit $commit"
done
[ -f "$source/Source.toml" ] || fail "The commit has no Source.toml in its root"
"$here/core.sh" "$source" "$commit" > "$room/core" || { cat "$room/core"; exit 1; }
cmp -s "$source/Source.lock" "$release/Source.lock" || fail "The release doesn't match the committed Source.lock"

mkdir "$room/source"
# Without .git, because Git can still be tidying it up in the background.
tar -C "$source" --anchored --exclude=./.git -cf - . | tar -C "$room/source" -xf -
chmod -R u+rwX,go+rX,go-w "$room/source"
install -m 755 "$here/apart.sh" "$room/apart"

# Runs `check source`, and puts the reason in $why when that fails.
run() {
  local code=0
  # A reader's program is the maker's own code. The core starts it through apart.sh, and it answers through a pipe,
  # from a place where it can't change the core, the package or this log.
  (cd "$room/source" && CHECKABLE_RUN_WITH=$room/apart "$check" source "$@" --cache "$room/cache") \
    > "$room/log" 2> "$room/said" || code=$?
  if [[ $1 == build || $1 == restore ]]; then
    mv "$room/log" "$room/reply"
    if ! jq -ers --argjson code "$code" 'select(length == 1) | .[0] |
      (if $code == 2 and .text == null then .error else .text end) | strings' "$room/reply" > "$room/log"; then
      muted "$room/reply"
      muted "$room/said"
      why="check source $1 gave no structured report"
      return 1
    fi
  fi
  cat "$room/said" >> "$room/log"
  muted "$room/log"
  case $code in
    0) return 0 ;;
    # With more than one package, the tool names the package on a line of its own first.
    1) why=$(grep -vxF -e "$folder:" "$room/log" | head -n 1) ;;
    *) why="check source $1 couldn't run: $(head -n 1 "$room/log")" ;;
  esac
  return 1
}

folder=.
run install --from "$release" || fail "$why"
digest=$(sed -n 's/^x86_64-unknown-linux-musl = "\([0-9a-f]\{64\}\)"$/\1/p' "$release/Source.lock")
"$room/cache/source-core/$digest" --help > "$room/commands" || fail "Couldn't read the installed core's commands"
# The core reads the TOML, so that nothing here can take a key for another one.
run manifest || fail "$why"
grep -m 1 '^{' "$room/log" > "$room/manifest"
"$HOME/.cargo/bin/cargo" +1.88.0 build --quiet --locked --manifest-path "$here/workflow-cli/Cargo.toml" \
  --target-dir "$here/../target" --bin evidence || fail "Couldn't build the Source check helper"
evidence=$here/../target/debug/evidence

# Hash the commit, not files a build can change.
for at in "${!paths[@]}"; do
  sum=$(git -C "$source" cat-file blob "${blobs[$at]}" | sha256sum | cut -d ' ' -f 1)
  printf '%s  %s\n' "$sum" "${paths[$at]}"
done > "$room/files"
"$evidence" plan "$room" "$programs" > "$room/plan" || fail "Invalid Source package plan"
mapfile -t folders < <(jq -r '.packages[].folder' "$room/plan")

warn() { echo "::warning title=Source check::$(escape "$1")"; }
while IFS= read -r path; do
  warn "$path belongs to no package of the Source.toml in the root, so nothing checked it"
done < <(jq -r '.unlisted[]' "$room/plan")

package() {
  [ -z "$why" ] || return 1
  if jq -e ".packages[$at].archive" "$room/plan" > /dev/null; then
    if ! "$evidence" archive "$room" "$at"; then
      why="Couldn't verify the archive in Originals.toml"
      return 1
    fi
    run restore --from-package "$room/archive$at" --package "$folder" --json || return 1
  elif [ "$restore" = true ]; then
    run restore --fetch --package "$folder" --json || return 1
  fi
  # `check source test` would only check the same files again: a build starts with that.
  run build "$room/package$at" --package "$folder" --json || return 1
  # The tool puts the package of a workspace in a folder with its path.
  if [ ! -f "$room/package$at/$folder/source.json" ]; then
    why="check source build gave no source.json"
    return 1
  fi
  if [ -d "$room/archive$at" ] && ! diff -qr "$room/archive$at" "$room/package$at/$folder" > "$room/diff"; then
    why="The rebuilt package differs from the archive in Originals.toml"
    return 1
  fi
}

for at in "${!folders[@]}"; do
  folder=${folders[$at]} where=''
  why=$(jq -r ".packages[$at].refusal // empty" "$room/plan")
  restore=$(jq -r ".packages[$at].restore" "$room/plan")
  [ "$folder" = . ] || where="$folder: "
  # A package that fails doesn't stop the others, so that each has a result of its own.
  if package; then
    mv "$room/reply" "$room/reply$at"
  else
    : > "$room/failed$at"
    echo "::error title=Source check::$(escape "$where$why")"
  fi
done

tree=$(git -C "$source" rev-parse "$commit^{tree}")
"$evidence" finish "$room" "$results" "$commit" "$core" "$tree" > "$room/result" || fail "Couldn't assemble Source check evidence"
failures=$(jq -r .failures "$room/result")
while IFS= read -r line; do warn "$line"; done < <(jq -r '.annotations[]' "$room/result")
while IFS= read -r -d '' line; do
  [ "$failures" != 0 ] || echo "::notice title=Source package::$(escape "$line")"
  # shellcheck disable=SC2016
  printf 'Passed: `%s`\n\n' "$(printf '%s' "$line" | tr -d '`' | tr '[:cntrl:]' ' ')" >> "$summary"
done < <(jq -j '.passed[] | ., "\u0000"' "$room/result")
# shellcheck disable=SC2016
printf 'Commit `%s`, source-core `%s`.\n' "$commit" "$core" >> "$summary"
[ "$failures" = 0 ] || fail "$failures of ${#folders[@]} packages failed, so this commit didn't pass"
