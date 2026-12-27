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
# The core reads the TOML, so that nothing here can take a key for another one.
run manifest || fail "$why"
grep -m 1 '^{' "$room/log" > "$room/manifest"
jq -e '.format == 1 and (.packages | length > 0)' "$room/manifest" > /dev/null || fail "check source manifest gave no packages"
mapfile -t folders < <(jq -r '.packages[].path' "$room/manifest")
workspace=$(jq -r .workspace "$room/manifest")

warn() { echo "::warning title=Source check::$(escape "$1")"; }
inside() { [[ $2 == . || $1 == "$2"/* ]]; }
for path in "${paths[@]}"; do
  [ "${path##*/}" = Source.toml ] && [ "$path" != Source.toml ] || continue
  for folder in "${folders[@]}"; do [ "$path" != "$folder/Source.toml" ] || continue 2; done
  warn "$path belongs to no package of the Source.toml in the root, so nothing checked it"
done

# Of the commit itself, because the folder can change during a run.
sums=()
for blob in "${blobs[@]}"; do
  sums+=("$(git -C "$source" cat-file blob "$blob" | sha256sum | cut -d ' ' -f 1)")
done

# Every file of the commit that a reader of this package could read or be, so not only the crate it's built from.
# A described reader is the core and Source.toml, so the package's own inputs and cases and the other members don't count.
# A program can be anywhere and read anything, so then every file counts.
reader_hash() {
  local at path other described
  described=$(jq --arg path "$1" '.packages[] | select(.path == $path) | .programs == []' "$room/manifest")
  for at in "${!paths[@]}"; do
    path=${paths[$at]}
    if [ "$described" != true ]; then
      :
    elif inside "$path" "$1"; then
      local own=${path#"$1"/}
      [[ $own != inputs/* && $own != tests/* ]] || continue
    else
      for other in "${folders[@]}"; do ! inside "$path" "$other" || continue 2; done
    fi
    printf '%s  %s\n' "${sums[$at]}" "$path"
  done | sha256sum | cut -d ' ' -f 1
}

# One package, in $folder: its pin in $pin and its warnings, or the reason in $why.
package() {
  local own='.packages[] | select(.path == $path)'
  if [ "$(jq --arg path "$folder" "$own | .programs | length" "$room/manifest")" != 0 ]; then
    if [ -z "$programs" ]; then
      why="this check only accepts readers that Source.toml describes, not one in [reader.programs]"
      return 1
    fi
    if [ "$(jq --arg path "$folder" "[$own | .programs[] | select(.use == \"inputs\")] | length" "$room/manifest")" = 0 ]; then
      why="a Source that reads with a program also needs a program for inputs, to check its files against the publisher"
      return 1
    fi
  fi
  # `check source test` would only check the same files again: a build starts with that.
  run build "$room/package$at" --package "$folder" || return 1
  # The tool puts the package of a workspace in a folder with its path.
  if [ ! -f "$built/source.json" ]; then
    why="check source build gave no source.json"
    return 1
  fi
  mapfile -t warnings < <(LC_ALL=C grep -aE '^(no ground for the rights|no check of its own|own check, not reviewed)' "$room/log" || true)
  pin=$(sha256sum < "$built/source.json" | cut -d ' ' -f 1)
}

passed=() failures=0
: > "$room/packages"
for at in "${!folders[@]}"; do
  folder=${folders[$at]} pin='' warnings=() where=''
  built=$room/package$at/$folder
  [ "$folder" = . ] || where="$folder: "
  # A package that fails doesn't stop the others, so that each has a result of its own.
  if package; then
    own=$(jq -c '{jurisdiction, name: .package.name, version: .package.version}' "$built/source.json")
    passed+=("$(jq -r '"\(.jurisdiction)-\(.name)@\(.version)"' <<< "$own") sha256:$pin")
    for line in "${warnings[@]}"; do warn "$where${line//$'\t'/: }"; done
  else
    failures=$((failures + 1))
    echo "::error title=Source check::$(escape "$where$why")"
    own=$(jq -c --arg path "$folder" '.packages[] | select(.path == $path) | {jurisdiction, name, version}' "$room/manifest")
  fi
  jq -n --arg folder "$folder" --argjson package "$own" --arg pin "$pin" --arg reader "$(reader_hash "$folder")" \
    --arg warnings "$(printf '%s\n' "${warnings[@]%%$'\t'*}")" '{
      folder: $folder,
      package: $package,
      result: (if $pin == "" then "failed" else "passed" end),
      manifest_sha256: (if $pin == "" then null else $pin end),
      reader_sha256: $reader,
      warnings: ($warnings | split("\n") | map(select(. != "")))
    }' >> "$room/packages"
done

about=(--arg commit "$commit" --arg core "$core" --arg repository "${GITHUB_REPOSITORY:-}" --arg workflow "${WORKFLOW_SHA:-}")
if [ "$workspace" = true ]; then
  # One file for all of them, named by its own digest, so that nobody can put together results of different runs.
  jq -s --arg tree "$(git -C "$source" rev-parse "$commit^{tree}")" --arg run "${GITHUB_RUN_ID:-}" \
    --arg attempt "${GITHUB_RUN_ATTEMPT:-}" "${about[@]}" '{
      format: "checkablelaw.source-check-workspace/1",
      result: (if all(.[]; .result == "passed") then "passed" else "failed" end),
      source: {repository: $repository, commit: $commit, tree: $tree},
      core: $core,
      workflow: $workflow,
      run: {id: $run, attempt: $attempt},
      packages: .
    }' "$room/packages" > "$room/result"
  kind=source-check-workspace
  [ "$failures" = 0 ] || kind=source-check-failed
  cp "$room/result" "$results/$kind.$core.$(sha256sum "$room/result" | cut -d ' ' -f 1).json"
elif [ "$failures" = 0 ]; then
  jq "${about[@]}" '{
      format: "checkablelaw.source-check/1",
      source: {repository: $repository, commit: $commit, folder: .folder},
      package: .package,
      manifest_sha256: .manifest_sha256,
      core: $core,
      warnings: .warnings,
      workflow: $workflow
    }' "$room/packages" > "$results/source-check.$core.$pin.json"
fi

for line in "${passed[@]}"; do
  [ "$failures" != 0 ] || echo "::notice title=Source package::$(escape "$line")"
  # shellcheck disable=SC2016
  printf 'Passed: `%s`\n\n' "$(printf '%s' "$line" | tr -d '`' | tr '[:cntrl:]' ' ')" >> "$summary"
done
# shellcheck disable=SC2016
printf 'Commit `%s`, source-core `%s`.\n' "$commit" "$core" >> "$summary"
[ "$failures" = 0 ] || fail "$failures of ${#folders[@]} packages failed, so this commit didn't pass"
