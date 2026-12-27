#!/bin/bash
# cli.sh <file>: downloads the command line tool `check` that cli.json names, and stops unless it's that very file.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=source-check/say.sh
. "$here/say.sh"
target=x86_64-unknown-linux-musl
version=$(jq -er .version "$here/cli.json")
want=$(jq -er --arg target "$target" '.sha256[$target]' "$here/cli.json")

url=https://github.com/checkablelaw/cli/releases/download/v$version/check-$version-$target
curl -fsSL --retry 3 -o "$1" "$url" || fail "Couldn't download $url"
got=$(sha256sum "$1" | cut -d ' ' -f 1)
[ "$got" = "$want" ] || fail "$url has sha256 $got, and this check wants $want"
chmod 755 "$1"
