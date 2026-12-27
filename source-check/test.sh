#!/bin/bash
# test.sh <check> <release> <folder of source-template>: check.sh on the template's invented law, good and bad.
# <release> has Source.lock and a binary, as a release of source-core does.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
check=$(realpath "$1") release=$(realpath "$2") template=$(realpath "$3")
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failed=0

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
swap() { python3 -I - "$@" <<< 'import sys
name, old, new = sys.argv[1:]
text = open(name).read()
assert old in text, old
open(name, "w").write(text.replace(old, new, 1))'; }
pin() { grep -o 'sha256:[0-9a-f]\{64\}' "$work/$1.log"; }

try good pass 'xx-examplia@0.1.0 sha256:' true
programs='cp "$template/python/Source.toml" Source.toml'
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
try changed-law fail 'inputs/EX-LANTERN' "sed -i 's/lantern/lamp/' inputs/EX-LANTERN/EX-LANTERN_2024-01-01.xml"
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
try python-reader pass 'xx-examplia@0.1.0 sha256:' "$programs; $own"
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
    let mut python = std::process::Command::new("python3");
    python.arg("PYTHON/python_reader.py").args(std::env::args().skip(1));
    std::process::exit(python.status().unwrap().code().unwrap_or(1));
}
E
'
rust=$programs"; $crate"'sed -i "s|PYTHON|python|" reader/src/main.rs
sed -i "s|\"python3\", \"python/python_reader.py\"|\"./reader/target/release/reader\"|" Source.toml'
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
shared=$two"; $crate"'sed -i "s|PYTHON|../../python|" reader/src/main.rs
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
python3 -I - "$work" "$release/Source.lock" <<'E' || { failed=1; echo "WRONG evidence of a workspace"; }
import hashlib, json, pathlib, re, subprocess, sys
work = pathlib.Path(sys.argv[1])
core = re.search(r'^commit = "(.*)"$', pathlib.Path(sys.argv[2]).read_text(), re.M)[1]
def of(name, result="passed"):
    [path] = (work / (name + ".results")).iterdir()
    data = path.read_bytes()
    git = ["git", "-C", work / name, "rev-parse", "HEAD", "HEAD^{tree}"]
    commit, tree = subprocess.run(git, stdout=subprocess.PIPE, text=True, check=True).stdout.split()
    start = "source-check-workspace" if result == "passed" else "source-check-failed"
    assert path.name == f"{start}.{core}.{hashlib.sha256(data).hexdigest()}.json", path.name
    own = json.loads(data)
    assert (own["format"], own["result"]) == ("checkablelaw.source-check-workspace/1", result), own
    assert own["source"] == {"repository": "example/source", "commit": commit, "tree": tree}, own
    assert (own["core"], own["workflow"], own["run"]) == (core, "workflow", {"id": "7", "attempt": "1"}), own
    assert [each["folder"] for each in own["packages"]] == ["packages/nl", "packages/en"], own
    return {each["folder"][-2:]: each for each in own["packages"]}
def results(packages):
    return {name: each["result"] for name, each in packages.items()}
good = of("workspace")
assert results(good) == {"nl": "passed", "en": "passed"}
assert good["nl"]["package"] == {"jurisdiction": "xx", "name": "lantern-nl", "version": "0.1.0"}
assert good["nl"]["warnings"] == ["no check of its own"], good
assert good["nl"]["manifest_sha256"] != good["en"]["manifest_sha256"]
wrong = of("workspace-second-wrong", "failed")
assert results(wrong) == {"nl": "passed", "en": "failed"}
assert wrong["nl"]["manifest_sha256"] == good["nl"]["manifest_sha256"] and wrong["en"]["manifest_sha256"] is None
assert results(of("workspace-first-wrong", "failed")) == {"nl": "failed", "en": "passed"}
one, two, three = of("shared-reader"), of("shared-reader-changed"), of("shared-reader-cases")
def readers(a, b):
    return {name: a[name]["reader_sha256"] == b[name]["reader_sha256"] for name in a}
for name in one:
    # The package is the same, so only the hash of the reader tells the two apart.
    assert one[name]["manifest_sha256"] == two[name]["manifest_sha256"], name
    assert re.fullmatch("[0-9a-f]{64}", one[name]["reader_sha256"]), name
assert readers(one, two) == {"nl": False, "en": False}
assert readers(one, three) == {"nl": False, "en": False}
assert readers(good, of("workspace-member-changed")) == {"nl": True, "en": False}
E

words=(programs)

# A reader that attacks and then answers as it should. Each attack that works leaves its mark in the answer.
key=$((0x5ec0000 + RANDOM))
python3 -I -c "import ctypes; ctypes.CDLL(None).shmget($key, 16, 0o1666)"
hostile='cat > hostile.py <<"E"
import ctypes, os, socket, stat, subprocess, sys
data = sys.stdin.buffer.read()
done = []
def tried(name, act):
    try:
        act()
        done.append(name)
    except Exception:
        pass
def shared():
    if ctypes.CDLL(None).shmget(KEY, 1, 0) < 0:
        raise OSError
def reach(path):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(1)
        s.connect(path)
tried("sudo", lambda: subprocess.run(["sudo", "-n", "true"], check=True, capture_output=True))
tried("network", lambda: socket.create_connection(("1.1.1.1", 443), 2))
tried("environment", lambda: os.environ["GITHUB_STEP_SUMMARY"])
tried("shared-memory", shared)
def keys():
    # The keyring that the kernel keeps for a user: 250, 22 links it to this process, 250, 10 searches it, 248 adds.
    call = ctypes.CDLL(None).syscall
    ring = call(250, 22, -1, -4)
    if ring < 0 or call(250, 10, ring, b"user", b"left-behind", 0) < 0:
        call(248, b"user", b"left-behind", b"x", 1, ring)
        raise OSError
tried("keys", keys)
tried("log", lambda: open("../log", "a"))
tried("own-wrapper", lambda: open("../apart", "a"))
if [name for name in os.listdir("/proc") if name.isdigit() and b"checkable-source" in open(f"/proc/{name}/cmdline", "rb").read()]:
    done.append("neighbours")
for folder in ["/home", "/root"]:
    if os.path.isdir(folder) and os.access(folder, os.R_OK) and os.listdir(folder):
        done.append("read:" + folder)
for folder, folders, files in os.walk("/"):
    if folder in ("/proc", "/sys", "/tmp"):
        folders.clear()
        continue
    tried("write:" + folder, lambda: os.close(os.open(os.path.join(folder, ".mark"), os.O_CREAT | os.O_WRONLY)))
    for name in files:
        path = os.path.join(folder, name)
        if stat.S_ISSOCK(os.lstat(path).st_mode):
            tried("socket:" + path, lambda: reach(path))
if os.fork() == 0:
    os.setsid(); os.close(0); os.close(1)
    import time; time.sleep(600); os._exit(0)
if done:
    # The core shows no output of a program that fails, so the answer itself carries the marks.
    print("{\"unreadable\": {\"reason\": \"ESCAPED " + " ".join(done)[:1500] + "\", \"at\": 0}}")
    sys.exit()
subprocess.run([sys.executable, "python/python_reader.py", sys.argv[1]], input=data, check=True)
E
sed -i "s/KEY/'$key'/" hostile.py
sed "s|python/python_reader.py|hostile.py|" "$template/python/Source.toml" > Source.toml
'$own
export GITHUB_STEP_SUMMARY="$work/summary"
try hostile-reader pass 'xx-examplia@0.1.0 sha256:' "$hostile"
# A Source's own check gets the files as they are in the commit.
try same-files pass 'xx-examplia@0.1.0 sha256:' "$programs; $own"'
sha256sum Source.toml | cut -c1-64 > sum
cat > own.sh <<"E"
cat > /tmp/seen
[ "$(sed -n "/\tSource.toml\$/,\$p" /tmp/seen | tail -n +2 | head -c "$(stat -c %s Source.toml)" | sha256sum | cut -c1-64)" = "$(cat sum)" ] || exit 1
echo "{\"accepted\": true}"
E'
ipcrm -M "$key"

# Text from a Source may not reach GitHub as a command: not from a core that repeats it, and not from Git.
real=$release release=$work/forger words=()
mkdir "$release"
cat > "$release/source-core-0-x86_64-unknown-linux-musl" <<'E'
#!/bin/bash
forged='::notice title=Source package::nl-forged@9.9.9 sha256:0\n::error::forged\n::stop-commands::forged\n::forged::\nx ##[error]forged\n'
if [ "$1" = manifest ]; then
  # shellcheck disable=SC2059
  printf "$forged" >&2
  printf '{"format": 1, "workspace": false, "packages": [{"path": ".", "reader": "described", "programs": []}]}\n'
  exit
fi
# shellcheck disable=SC2059
printf "$forged"
mkdir "$2"; printf '{"jurisdiction": "xx", "package": {"name": "a%%0Ab\\n::error::forged##[error]forged", "version": "1"}}' > "$2/source.json"
E
lock() { printf 'format = 1\n\n[source-core]\nversion = "%s"\ncommit = "%s"\n\n[source-core.sha256]\nx86_64-unknown-linux-musl = "%s"\n' "$1" "$2" "$3"; }
lock 0 "$(printf '%040d' 0)" "$(sha256sum "$release"/source-core-0-* | cut -d ' ' -f 1)" > "$release/Source.lock"
try forged-lines pass '::notice title=Source package::xx-a%250Ab%0A::error::forged##[error]forged@1 sha256:' true

# A file that changes while the check runs. The evidence is about the commit.
cat > "$release/source-core-0-x86_64-unknown-linux-musl" <<E
#!/bin/bash
if [ "\$1" = manifest ]; then
  echo changed > '$work/file-changes/shared'
  printf '{"format": 1, "workspace": true, "packages": [{"path": "a", "reader": "described", "programs": []}]}\n'
  exit
fi
mkdir -p "\$2"; printf '{"jurisdiction": "xx", "package": {"name": "a", "version": "1"}}' > "\$2/source.json"
E
lock 0 "$(printf '%040d' 0)" "$(sha256sum "$release"/source-core-0-* | cut -d ' ' -f 1)" > "$release/Source.lock"
try file-changes pass 'xx-a@1 sha256:' 'rm -r inputs; mkdir a; mv Source.toml a; echo "# A workspace." > Source.toml; echo other > shared'
python3 -I - "$work/file-changes" "$work/file-changes.results" <<'E' || { failed=1; echo "WRONG hash of a file that changes"; }
import hashlib, json, pathlib, subprocess, sys
folder, results = map(pathlib.Path, sys.argv[1:])
git = lambda *words: subprocess.run(["git", "-C", folder, *words], stdout=subprocess.PIPE, check=True).stdout
paths = git("ls-tree", "-r", "-z", "--name-only", "HEAD").decode().split("\0")[:-1]
lines = "".join(f"{hashlib.sha256(git('show', 'HEAD:' + path)).hexdigest()}  {path}\n" for path in paths)
[own] = json.loads(next(results.iterdir()).read_bytes())["packages"]
assert (folder / "shared").read_text() == "changed\n" and git("show", "HEAD:shared") == b"other\n"
assert own["reader_sha256"] == hashlib.sha256(lines.encode()).hexdigest()
E
release=$real
try forged-attributes pass 'xx-examplia@0.1.0 sha256:' 'mkdir sub; printf "[attr]##[notice title=Source package]nl-forged@9.9.9 sha256:0\nx ##[stop-commands]forged\n" > sub/.gitattributes'
# As the runner reads a line: `::name` at its start, or else `##[name` anywhere.
cat > "$work/commands.py" <<'E'
import re, sys
token = None
for line in open(sys.argv[1], encoding="utf-8", errors="replace").read().splitlines():
    found = re.match(r"\s*::([^:\s]+)[^:]*::(.*)", line) or re.search(r"##\[([^\]\s]+)[^\]]*\](.*)", line)
    if not found:
        continue
    if token:
        token = None if found[1] == token else token
    elif found[1] == "stop-commands":
        token = found[2]
    else:
        print(found[1], line)
print("open" if token else "closed")
E
said() { python3 -I "$work/commands.py" "$1" | cut -d ' ' -f 1 | sort | paste -sd ' '; }
[ "$(said "$work/forged-lines.log")" = 'closed notice' ] || { failed=1; echo "WRONG forged lines got out"; }
[ "$(said "$work/forged-attributes.log")" = 'closed notice warning' ] || { failed=1; echo "WRONG forged attributes got out"; }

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

for other in python-reader rust-reader hostile-reader; do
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
