#!/bin/bash
# test.sh <check> <release> <folder of source-template>: check.sh on the template's invented law, good and bad.
# <release> has Source.lock and a binary, as a release of source-core does.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
check=$(realpath "$1") release=$(realpath "$2") template=$(realpath "$3")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0
rustc --edition 2024 "$here/test.rs" -o "$work/helper"
rustc --edition 2024 -C strip=symbols "$here/program_reader.rs" -o "$work/program_reader"
fixture() {
  mkdir described
  cp "$template/Source.toml" described/
  cp "$release"/source-core-*-x86_64-unknown-linux-musl described/core
  cp "$work/program_reader" .
}

words=()
# <name> <pass or fail> <text the log has to hold> <command that changes the Source>
try() {
  local folder="$work/$1" code=0 result=fail
  mkdir "$folder" "$work/$1.results"
  git -C "$template" archive HEAD | tar -x -C "$folder"
  # The template's other examples are packages of their own.
  rm -r "$folder/profiles" "$folder/python/Source.toml"
  cp "$release/Source.lock" "$folder"
  (cd "$folder" && eval "$4")
  git -C "$folder" init -q
  git -C "$folder" add -A -f 2> /dev/null
  git -C "$folder" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -q -m test 2> /dev/null
  [ "$1" != changed-after-commit ] || echo >> "$folder/Source.toml"
  if [ "$1" = ignored-file ]; then mkdir -p "$folder/rust/target"; echo > "$folder/rust/target/extra"; fi
  if [ "$1" = line-endings ]; then git clone -q "$folder" "$folder.clone"; folder=$folder.clone; fi
  local commit
  commit=$(git -C "$folder" rev-parse HEAD)
  [ "$1" != another-commit ] || commit=${commit//[0-9a-f]/0}
  WORKFLOW_SHA=workflow GITHUB_REPOSITORY=example/source GITHUB_RUN_ID=7 GITHUB_RUN_ATTEMPT=1 \
    "$here/check.sh" "$check" "$release" "$folder" "$commit" "$work/$1.results" "${words[@]}" > "$work/$1.log" 2>&1 || code=$?
  [ "$code" != 0 ] || result=pass
  # One file of evidence for a run that passed, and never one with that name for a run that didn't.
  local kept=0
  [ "$result" = fail ] || kept=1
  if [ "$result" = "$2" ] && grep -qF -- "$3" "$work/$1.log" &&
    [ "$(find "$work/$1.results" -type f ! -name 'source-check-failed.*' | wc -l)" = "$kept" ]; then
    echo "ok    $1: $result"
  else
    failed=1
    echo "WRONG $1: $result, not $2 with: $3"
    sed 's/^/        /' "$work/$1.log"
  fi
}
# <file> <text in it> <text in its place, once>
swap() { "$work/helper" swap "$@"; }
pin() { grep -o 'sha256:[0-9a-f]\{64\}' "$work/$1.log"; }

try good pass 'xx-examplia@0.1.0 sha256:' true
try unapproved-lock fail 'approved source-core' 'echo >> Source.lock'
if [ -e "$here/cores/0.20.0-documents.1.lock" ]; then
  failed=1
  echo 'WRONG blocked documents core is approved'
fi
pdf=inputs/EX-LANTERN/EX-LANTERN_2023-01-01.pdf
"$work/helper" commands "$work/good.log" | grep -F "warning ::warning title=Source check::edition_not_read: EX-LANTERN 2023-01-01: $pdf:" ||
  { failed=1; echo 'WRONG unread edition annotation'; }
if ! cmp -s "$release/Source.lock" "$here/cores/0.19.0.lock"; then
  xml=inputs/EX-LANTERN/EX-LANTERN_2024-01-01.xml
  try missing-xml fail 'unsupported publisher URL' "rm $xml"
  "$work/helper" commands "$work/missing-xml.log" | grep -Fx "error ::error title=Source check::check source restore couldn't run: $xml: unsupported publisher URL" ||
    { failed=1; echo 'WRONG restore annotation'; }
  (cd "$work/good" && "$check" source install --from "$release" --cache "$work/cache" &&
    "$check" source build "$work/package" --cache "$work/cache") > "$work/build.log"
  export SOURCE_CHECK_ARCHIVES=$work/archives
  mkdir "$SOURCE_CHECK_ARCHIVES"
  tar -czf "$work/package.tar.gz" -C "$work/package" inputs editions source.json
  hash=$(sha256sum "$work/package.tar.gz" | cut -d ' ' -f 1)
  mv "$work/package.tar.gz" "$SOURCE_CHECK_ARCHIVES/$hash"
  cat > "$work/Originals.toml" <<EOF
format = 1
[[archives]]
package = "."
url = "https://github.com/example/source/releases/download/v1/examplia.tar.gz"
bytes = $(stat -c%s "$SOURCE_CHECK_ARCHIVES/$hash")
sha256 = "$hash"
EOF
  try archived pass "$(pin good)" 'cp "$work/Originals.toml" .; rm "$xml"'
  try other-repo fail 'Invalid Source package plan' 'swap "$work/Originals.toml" example/source other/source; cp "$work/Originals.toml" .'
  printf X | dd of="$SOURCE_CHECK_ARCHIVES/$hash" conv=notrunc status=none
  try changed-archive fail 'SHA-256 differs' 'cp "$work/archived/Originals.toml" .; rm "$xml"'
  unset SOURCE_CHECK_ARCHIVES
fi
real_check=$check
check=$work/exit-two-cli
cat > "$check" <<'E'
#!/bin/bash
case $2 in
  restore|build) echo '{"error":"unsupported publisher URL%0A\n::error::forged"}'; exit 2 ;;
  *) exec "$REAL_CHECK" "$@" ;;
esac
E
chmod +x "$check"
export REAL_CHECK=$real_check
try exit-two fail "couldn't run: unsupported publisher URL%250A" true
check=$real_check
programs='fixture; sed "s|\"python3\", \"python/python_reader.py\"|\"./program_reader\"|g" "$template/python/Source.toml" > Source.toml'
try program-refused fail 'only accepts readers that Source.toml describes' "$programs"
try own-program-refused fail 'only accepts readers that Source.toml describes' 'swap Source.toml "[[works]]" "[reader.programs]
inputs = [\"true\"]

[[works]]"'
# The core says which programs there are, so no spelling of a key hides one.
try odd-program-refused fail 'only accepts readers that Source.toml describes' 'swap Source.toml "[[works]]" "[ \"reader\" . \"\\u0070rograms\" ]
inputs = [\"true\"]

[[works]]"'
try no-own-check pass '::warning title=Source check::no check of its own' true
try in-subfolder fail 'no Source.toml in its root' 'mkdir law; mv Source.toml tests outline.json inputs law; sed -i "s|^inputs/|law/inputs/|" .gitattributes'
try beside-the-package pass '::warning title=Source check::deep/.hidden/Source.toml belongs to no package' 'mkdir -p deep/.hidden; echo > deep/.hidden/Source.toml'
evidence='swap Source.toml "[[rights.evidence]]
statement = \"Every text here was invented for this template and is under CC BY 4.0.\"
source = \"NOTICE\"
checked_on = \"2026-12-22\"
" "'
try no-ground pass '::warning title=Source check::no ground for the rights' "$evidence\""
try rights-unknown pass 'xx-examplia@0.1.0 sha256:' 'swap Source.toml "retain = \"permitted\"" "retain = \"unknown\""; swap Source.toml "redistribute = \"permitted\"" "redistribute = \"forbidden\""'
required='swap Source.toml "attribution = \"permitted\"" "attribution = \"required\""'
named=$required'; swap Source.toml "source = \"NOTICE\"" "source = \"NOTICE\"
attribution = \"Source: Examplia Gazette\""'
try attribution pass 'xx-examplia@0.1.0 sha256:' "$named; echo 'Source: Examplia Gazette' >> inputs/PROVENANCE.md"
try attribution-not-repeated fail 'rights.evidence' "$named"
try attribution-without-text fail 'rights.attribution is required' "$required"
try redistribute-required fail 'rights.redistribute' 'swap Source.toml "redistribute = \"permitted\"" "redistribute = \"required\""'
try no-retain fail 'rights.retain' 'swap Source.toml "retain = \"permitted\"" ""'
try prefix fail 'package.name has no' 'swap Source.toml "name = \"examplia\"" "name = \"xx-examplia\""'
try country fail "'jurisdiction' is two" 'swap Source.toml "jurisdiction = \"xx\"" "jurisdiction = \"XX\""'
try version fail 'package.version looks like' 'swap Source.toml "version = \"0.1.0\"" "version = \"1\""'
try unknown-key fail 'unknown_key' 'swap Source.toml "[rights]" "[rights]
retian = \"permitted\""'
try former-file fail 'former_file' 'echo "{}" > facts.json'
try changed-law fail 'own_digest_mismatch' "sed -i 's/lantern/lamp/' inputs/EX-LANTERN/EX-LANTERN_2024-01-01.xml"
"$work/helper" commands "$work/changed-law.log" | grep -Fx $'error ::error title=Source check::own_digest_mismatch\tinputs/EX-LANTERN/EX-LANTERN_2024-01-01.xml' ||
  { failed=1; echo 'WRONG changed-law annotation'; }
wrong='swap tests/cases.toml "edition = \"2024-01-01\"" "edition = \"2025-01-01\""'
try wrong-answer fail '::error title=Source check::case_differs_from_file' "$wrong"
try no-manifest fail 'no Source.toml in its root' 'rm Source.toml'
try changed-after-commit fail 'differ from commit' true
try another-commit fail "aren't those of commit" true
try ignored-file fail 'differ from commit' true
try line-endings fail "inputs/PROVENANCE.md isn't the file in commit" 'echo "inputs/PROVENANCE.md text eol=crlf" > .gitattributes'

# shellcheck disable=SC2016
try odd-names pass 'xx-examplia@0.1.0 sha256:' 'mkdir -- "-x ##[notice]x"; echo a > a; echo b > "\"a\""; echo c > "./-x ##[notice]x/c"'
try not-utf8 fail "A file name isn't UTF-8" 'mkdir "$(printf "law\\xff")"; echo > "$(printf "law\\xff/x")"'

# A link gives bytes that the commit doesn't hold.
law=inputs/EX-LANTERN/EX-LANTERN_2024-01-01.xml
cp "$template/$law" "$template/Source.toml" "$work"
try link-to-law fail "$law isn't a regular file" "ln -sf $work/${law##*/} $law"
try link-to-manifest fail "Source.toml isn't a regular file" "ln -sf $work/Source.toml Source.toml"

# Whatever the maker ships as a test or validator changes nothing.
try own-validator fail 'package.name has no' 'swap Source.toml "name = \"examplia\"" "name = \"source-examplia\""
  sed -i "s/^pub fn check_package(.*{$/&\n    return Ok(());/" rust/src/source.rs
  mkdir -p rust/target/release && printf "#!/bin/sh\nexit 0\n" > rust/target/release/checkable-source && chmod +x rust/target/release/checkable-source'

# From here on with programs, which the workflow doesn't accept yet.
words=(programs)
own='cat > own.sh <<"E"
cat > /dev/null
echo "{\"accepted\": true}"
E
swap Source.toml "[reader.programs]" "[reader.programs]
inputs = [\"sh\", \"own.sh\"]"'
try external-reader pass 'xx-examplia@0.1.0 sha256:' "$programs; $own"
try no-check-of-files fail 'also needs a program for inputs' "$programs"
try own-check-refuses fail "own check refused it: another language" "$programs; $own"'
cat > own.sh <<"E"
cat > /dev/null
echo "{\"refused\": \"another language\"}"
E'
try reviewed-by-nobody pass '::warning title=Source check::own check, not reviewed' "$programs; $own"
crate='mkdir -p reader/src
printf "[package]\nname = \"reader\"\nversion = \"0.1.0\"\nedition = \"2024\"\n" > reader/Cargo.toml
printf "version = 4\n\n[[package]]\nname = \"reader\"\nversion = \"0.1.0\"\n" > reader/Cargo.lock
cat > reader/src/main.rs <<"E"
fn main() {
    let root = std::env::current_exe().unwrap();
    let status = std::process::Command::new(root.ancestors().nth(4).unwrap().join("program_reader"))
        .args(std::env::args().skip(1)).status().unwrap();
    std::process::exit(status.code().unwrap_or(1));
}
E
'
rust=$programs"; $crate"'sed -i "s|./program_reader|./reader/target/release/reader|" Source.toml'
try rust-reader pass 'xx-examplia@0.1.0 sha256:' "$rust; $own"
try unknown-program fail 'unknown_key' "$programs; $own"'; swap Source.toml "[reader.programs]" "[reader.programs]
other = [\"true\"]"'
words=()

# A workspace. Whichever package the maker works on, every member is built and has a result of its own.
two='mkdir -p packages/nl; mv Source.toml tests outline.json inputs packages/nl; cp -r packages/nl packages/en
swap packages/nl/Source.toml "name = \"examplia\"" "name = \"lantern-nl\""
swap packages/en/Source.toml "name = \"examplia\"" "name = \"lantern-en\""
printf "[workspace]\nmembers = [\"packages/nl\", \"packages/en\"]\n" > Source.toml
echo "packages/*/inputs/** -text" >> .gitattributes'
try workspace pass 'xx-lantern-en@0.1.0 sha256:' "$two"
try workspace-member-changed pass 'xx-lantern-en@0.1.0 sha256:' "$two"'
echo "# Another line." >> packages/en/Source.toml; echo "# Another line." >> packages/nl/tests/cases.toml'
try workspace-second-wrong fail '::error title=Source check::packages/en: case_differs_from_file' "$two; cd packages/en; $wrong"
try workspace-first-wrong fail '::error title=Source check::packages/nl: case_differs_from_file' "$two; cd packages/nl; $wrong"
try workspace-missing-member fail 'packages/en' "$two; rm -r packages/en"
try workspace-same-name fail 'has the name of packages/nl' "$two"'; swap packages/en/Source.toml lantern-en lantern-nl'
try workspace-unlisted pass '::warning title=Source check::packages/en/Source.toml belongs to no package' \
  "$two"'; swap Source.toml ", \"packages/en\"" ""'
try workspace-backslash pass 'xx-lantern-en@0.1.0 sha256:' "$two"'; mv packages/en "packages/e\\n"; swap Source.toml packages/en "packages/e\\\\n"'
[ "$(pin workspace-backslash)" = "$(pin workspace)" ] || { failed=1; echo 'WRONG pin in a folder with a backslash'; }
try workspace-dash fail '::error title=Source check::-x: case_differs_from_file' \
  "$two; (cd packages/en; $wrong)"'; mv packages/en ./-x; swap Source.toml packages/en -x; echo "/-x/inputs/** -text" >> .gitattributes'
try workspace-percent fail '::error title=Source check::a%25b: case_differs_from_file' \
  "$two; (cd packages/en; $wrong)"'; mv packages/en "a%b"; swap Source.toml packages/en "a%b"; echo "/a%b/inputs/** -text" >> .gitattributes'
try workspace-program fail 'packages/en: this check only accepts' "$two"'; swap packages/en/Source.toml "[[works]]" "[reader.programs]
inputs = [\"true\"]

[[works]]"'

# The maker's own choice of one package keeps working, also when the other one is wrong.
choice() {
  (cd "$work/workspace-second-wrong" && "$check" source install --from "$release" --cache "$work/cache" &&
    "$check" source build "$work/choice-$1" --package "packages/$1" --cache "$work/cache") > "$work/choice-$1.log" 2>&1
}
if choice nl && ! choice en; then echo 'ok    choice of one package'; else failed=1; echo 'WRONG choice of one package'; cat "$work"/choice-*.log; fi

# One reader for both members, and then the same with another line in it.
words=(programs)
shared=$two"; $crate"'fixture
printf "cat > /dev/null\necho \"{\\\\\"accepted\\\\\": true}\"\n" > own.sh
for own in nl en; do
  sed -i "/^\[reader\.edition\]/,/^\[\[works\]\]/{/^\[\[works\]\]/!d}" packages/$own/Source.toml
  swap packages/$own/Source.toml "[[works]]" "[reader.programs]
edition = [\"../../reader/target/release/reader\"]
list = [\"../../reader/target/release/reader\"]
parts = [\"../../reader/target/release/reader\"]
inputs = [\"sh\", \"../../own.sh\"]

[[works]]"
done'
try shared-reader pass 'xx-lantern-en@0.1.0 sha256:' "$shared"
try shared-reader-changed pass 'xx-lantern-en@0.1.0 sha256:' "$shared; echo '// Another reader.' >> reader/src/main.rs"
# A program can read any file, so also one between the cases of the other member.
try shared-reader-cases pass 'xx-lantern-en@0.1.0 sha256:' "$shared"'; echo "# Another line." >> packages/en/tests/cases.toml'

core=$(sed -n 's/^commit = "\(.*\)"$/\1/p' "$release/Source.lock")
evidence() {
  local file prefix=source-check-workspace result=passed
  local -a files=("$work/$1.results"/*)
  [ "${#files[@]}" = 1 ]
  file=${files[0]}
  if [[ $2$3 == *failed* ]]; then prefix=source-check-failed; result=failed; fi
  [ "${file##*/}" = "$prefix.$core.$(sha256sum < "$file" | cut -d ' ' -f 1).json" ]
  jq -e --arg core "$core" --arg result "$result" --arg nl "$2" --arg en "$3" \
    --arg commit "$(git -C "$work/$1" rev-parse HEAD)" --arg tree "$(git -C "$work/$1" rev-parse 'HEAD^{tree}')" '
    .format == "checkablelaw.source-check-workspace/1" and .result == $result and
    .source == {repository:"example/source",commit:$commit,tree:$tree} and
    .core == $core and .workflow == "workflow" and .run == {id:"7",attempt:"1"} and
    [.packages[].folder] == ["packages/nl","packages/en"] and [.packages[].result] == [$nl,$en]' "$file" >/dev/null
  jq '.packages' "$file" > "$work/$1.json"
}
for case in workspace workspace-member-changed shared-reader shared-reader-changed shared-reader-cases; do
  evidence "$case" passed passed
done
evidence workspace-second-wrong passed failed
evidence workspace-first-wrong failed passed
jq -es '.[0] as $good | .[1] as $bad | .[2] as $changed |
  $good[0].package == {jurisdiction:"xx",name:"lantern-nl",version:"0.1.0"} and
  ($good[0].warnings | length == 3 and .[:2] == ["no check of its own", "edition_not_read"] and
    (.[2] | startswith("first_day_not_compared_with_the_file:") and contains("EX-LANTERN 2024-01-01, EX-LANTERN 2025-01-01"))) and
  $good[0].manifest_sha256 != $good[1].manifest_sha256 and
  $bad[0].manifest_sha256 == $good[0].manifest_sha256 and $bad[1].manifest_sha256 == null and
  $good[0].reader_sha256 == $changed[0].reader_sha256 and $good[1].reader_sha256 != $changed[1].reader_sha256' \
  "$work"/{workspace,workspace-second-wrong,workspace-member-changed}.json >/dev/null
jq -es '.[0] as $a | .[1] as $b | .[2] as $c | all(range(2); . as $i |
  $a[$i].manifest_sha256 == $b[$i].manifest_sha256 and ($a[$i].reader_sha256 | test("^[0-9a-f]{64}$")) and
  $a[$i].reader_sha256 != $b[$i].reader_sha256 and $a[$i].reader_sha256 != $c[$i].reader_sha256)' \
  "$work"/{shared-reader,shared-reader-changed,shared-reader-cases}.json >/dev/null

export GITHUB_STEP_SUMMARY="$work/summary"
try isolated-reader pass 'xx-examplia@0.1.0 sha256:' "$programs; $own"'
cp "$work/helper" helper
for ns in net ipc pid mnt; do readlink "/proc/self/ns/$ns" > "$ns"; done
cat > own.sh <<"E"
cat > /dev/null
./helper isolation || exit 1
echo "{\"accepted\": true}"
E'
# A Source's own check gets the files as they are in the commit.
try same-files pass 'xx-examplia@0.1.0 sha256:' "$programs; $own"'
sha256sum Source.toml | cut -c1-64 > sum
cat > own.sh <<"E"
cat > /tmp/seen
[ "$(sed -n "/\tSource.toml\$/,\$p" /tmp/seen | tail -n +2 | head -c "$(stat -c %s Source.toml)" | sha256sum | cut -c1-64)" = "$(cat sum)" ] || exit 1
echo "{\"accepted\": true}"
E'

# Text from a Source may not reach GitHub as a command: not from a core that repeats it, and not from Git.
real=$release release=$work/forger words=()
original=$here
here=$work/check
cp -r "$original" "$here"
mkdir "$release"
cat > "$release/source-core-0-x86_64-unknown-linux-musl" <<'E'
#!/bin/bash
if [ "$1" = --help ]; then echo '  build-package <empty-folder>'; exit; fi
forged='::notice title=Source package::nl-forged@9.9.9 sha256:0\n::error::forged\n::stop-commands::forged\n::forged::\nx ##[error]forged\n'
if [ "$1" = manifest ]; then
  # shellcheck disable=SC2059
  printf "$forged" >&2
  printf '{"format": 1, "workspace": false, "packages": [{"path": ".", "jurisdiction": "xx", "name": "a%%0Ab\\n::error::forged##[error]forged", "version": "1", "reader": "described", "programs": []}]}\n'
  exit
fi
# shellcheck disable=SC2059
printf "$forged"
mkdir "$2"; printf '{"jurisdiction": "xx", "package": {"name": "a%%0Ab\\n::error::forged##[error]forged", "version": "1"}}' > "$2/source.json"
E
lock() { printf 'format = 1\n\n[source-core]\nversion = "%s"\ncommit = "%s"\n\n[source-core.sha256]\nx86_64-unknown-linux-musl = "%s"\n' "$1" "$2" "$3"; }
lock 0 "$(printf '%040d' 0)" "$(sha256sum "$release"/source-core-0-* | cut -d ' ' -f 1)" > "$release/Source.lock"
cp "$release/Source.lock" "$here/cores/0.lock"
try forged-lines pass '::notice title=Source package::xx-a%250Ab%0A::error::forged##[error]forged@1 sha256:' true

# A file that changes while the check runs. The evidence is about the commit.
cat > "$release/source-core-0-x86_64-unknown-linux-musl" <<E
#!/bin/bash
if [ "\$1" = --help ]; then echo '  build-package <empty-folder>'; exit; fi
if [ "\$1" = manifest ]; then
  echo changed > '$work/file-changes/shared'
  printf '{"format": 1, "workspace": true, "packages": [{"path": "a", "jurisdiction": "xx", "name": "a", "version": "1", "reader": "described", "programs": []}]}\n'
  exit
fi
mkdir -p "\$2"; printf '{"jurisdiction": "xx", "package": {"name": "a", "version": "1"}}' > "\$2/source.json"
E
lock 0 "$(printf '%040d' 0)" "$(sha256sum "$release"/source-core-0-* | cut -d ' ' -f 1)" > "$release/Source.lock"
cp "$release/Source.lock" "$here/cores/0.lock"
try file-changes pass 'xx-a@1 sha256:' 'rm -r inputs; mkdir a; mv Source.toml a; echo "# A workspace." > Source.toml; echo other > shared'
(
  cd "$work/file-changes"
  [ "$(cat shared)" = changed ] && [ "$(git show HEAD:shared)" = other ] || exit 1
  hash=$(git ls-tree -rz --name-only HEAD | while IFS= read -rd '' path; do
    printf '%s  %s\n' "$(git show "HEAD:$path" | sha256sum | cut -d ' ' -f 1)" "$path"
  done | sha256sum | cut -d ' ' -f 1)
  jq -e --arg hash "$hash" '([.packages[].reader_sha256] == [$hash])' "$work/file-changes.results"/*.json >/dev/null
)
release=$real here=$original
try forged-attributes pass 'xx-examplia@0.1.0 sha256:' 'mkdir sub; printf "[attr]##[notice title=Source package]nl-forged@9.9.9 sha256:0\nx ##[stop-commands]forged\n" > sub/.gitattributes'
# As the runner reads a line: `::name` at its start, or else `##[name` anywhere.
said() { "$work/helper" commands "$1" | cut -d ' ' -f 1 | sort | paste -sd ' '; }
[ "$(said "$work/forged-lines.log")" = 'closed notice' ] || { failed=1; echo "WRONG forged lines got out"; }
[ "$(said "$work/forged-attributes.log")" = 'closed notice warning warning warning' ] || { failed=1; echo "WRONG forged attributes got out"; }

# Getting the commit: its message is text of the Source too.
mkdir -p "$work/server/example"
cp -r "$work/good" "$work/server/example/source"
git -C "$work/server/example/source" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
  commit -q --allow-empty -m '##[notice title=Source package]nl-forged@9.9.9'
tip=$(git -C "$work/server/example/source" rev-parse HEAD)
get() {
  GITHUB_SERVER_URL=file://$work/server REPOSITORY=example/source COMMIT=$1 TOKEN=secret-token \
    "$here/get.sh" "$work/$2" > "$work/$2.log" 2>&1
}
if get "$tip" got && [ "$(git -C "$work/got" rev-parse HEAD)" = "$tip" ] && [ "$(said "$work/got.log")" = closed ] &&
  ! grep -rqE "secret-token|$(printf 'x-access-token:secret-token' | base64)" "$work/got" "$work/got.log"; then
  echo 'ok    get'
else
  failed=1; echo 'WRONG get'; cat "$work/got.log"
fi
if get "${tip//[0-9a-f]/0}" not-got || [ "$(said "$work/not-got.log")" != 'closed error' ]; then failed=1; echo 'WRONG get another commit'; fi

# The tool that the workflow downloads is the one that cli.json names, or none.
mkdir "$work/bin"
cat > "$work/bin/curl" <<'E'
#!/bin/bash
while [ $# -gt 1 ]; do [ "$1" != -o ] || cp "$DOWNLOAD" "$2"; shift; done
[ -e "$DOWNLOAD" ]
E
chmod +x "$work/bin/curl"
cp "$here/cli.sh" "$here/say.sh" "$work/bin"
printf '{"version": "9.9.9", "sha256": {"x86_64-unknown-linux-musl": "%s"}}' "$(sha256sum "$check" | cut -d ' ' -f 1)" > "$work/bin/cli.json"
tool() { DOWNLOAD=$1 PATH=$work/bin:$PATH "$work/bin/cli.sh" "$work/tool" > "$work/tool.log" 2>&1; }
if tool "$check" && cmp -s "$check" "$work/tool"; then echo 'ok    tool'; else failed=1; echo 'WRONG tool'; fi
if tool "$here/say.sh" || ! grep -q 'this check wants' "$work/tool.log"; then failed=1; echo 'WRONG another tool'; fi
if tool "$work/nowhere" || ! grep -q "Couldn't download" "$work/tool.log"; then failed=1; echo 'WRONG no tool'; fi

# Which core the workflow builds: only an approved one, and only when the whole lock is that of the release.
mkdir "$work/cores"
one=$(printf '1%.0s' {1..40}) two=$(printf '2%.0s' {1..40})
lock 1.0.0 "$one" good > "$work/cores/1.0.0.lock"
lock 1.1.0 "$two" good > "$work/cores/1.1.0.lock"
core() { # <name> <exit code> <text it has to print> <command that makes Source.lock>
  local folder="$work/core-$1" code=0
  mkdir "$folder"
  (cd "$folder" && echo > other && eval "$4")
  git -C "$folder" init -q
  git -C "$folder" add -A -f
  git -C "$folder" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false commit -q -m test
  [ "$1" != changed-later ] || lock 1.0.0 "$one" good > "$folder/Source.lock"
  "$here/core.sh" "$folder" "$(git -C "$folder" rev-parse HEAD)" "$work/cores" > "$folder.log" 2>&1 || code=$?
  if [ "$code" = "$2" ] && grep -qF -- "$3" "$folder.log"; then
    echo "ok    core $1"
  else
    failed=1
    echo "WRONG core $1: exit code $code"
    sed 's/^/        /' "$folder.log"
  fi
}
core approved 0 "commit=$one" 'lock 1.0.0 "$one" good > Source.lock'
core newer 0 "commit=$two" 'lock 1.1.0 "$two" good > Source.lock'
core missing 1 'no file Source.lock in its root' true
core in-subfolder 1 'no file Source.lock in its root' 'mkdir a; lock 1.0.0 "$one" good > a/Source.lock'
core link 1 'no file Source.lock in its root' 'ln -s "$work/cores/1.0.0.lock" Source.lock'
core another-commit 1 'one of: 1.0.0 1.1.0' 'lock 1.0.0 "$two" good > Source.lock'
core another-binary 1 'one of: 1.0.0 1.1.0' 'lock 1.0.0 "$one" bad > Source.lock'
core changed-later 1 'one of: 1.0.0 1.1.0' 'lock 1.0.0 "$one" bad > Source.lock'
core empty 1 'one of: 1.0.0 1.1.0' ': > Source.lock'

for other in external-reader rust-reader isolated-reader; do
  [ "$(pin good)" = "$(pin "$other")" ] || { failed=1; echo "WRONG $other: another package than good"; }
done
if ps -eo uid= | awk '$1 >= 100000 { found = 1 } END { exit !found }'; then failed=1; echo "WRONG a reader's program still runs"; fi
if compgen -G '/var/tmp/source-check.*' > /dev/null; then failed=1; echo "WRONG files left in /var/tmp"; fi
# The Registry compares this file byte for byte.
diff - "$here/caller.yml" <<'E' || { failed=1; echo "WRONG caller.yml"; }
name: Source check
on:
  push:
  pull_request:
  workflow_dispatch:
permissions:
  contents: read
jobs:
  checkable-law:
    uses: checkablelaw/actions/.github/workflows/source-check.yml@<full commit>
E
exit "$failed"
