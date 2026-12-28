#!/bin/bash
# cli.sh <file> [cli.json]: download the exact CLI pinned by the calling action.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=source-check/say.sh
. "$here/say.sh"
target=x86_64-unknown-linux-musl
pin=${2:-$here/cli.json}
version=$(jq -er .version "$pin")
want=$(jq -er --arg target "$target" '.sha256[$target]' "$pin")

url=https://github.com/checkablelaw/cli/releases/download/v$version/check-$version-$target
curl -fsSL --retry 3 -o "$1" "$url" || fail "Couldn't download $url"
got=$(sha256sum "$1" | cut -d ' ' -f 1)
[ "$got" = "$want" ] || fail "$url has sha256 $got, and this check wants $want"
chmod 755 "$1"
