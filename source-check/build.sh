#!/bin/bash
# build.sh <folder with the source of source-core> [<target>]: builds the Linux binary of a release and prints where it is.
# `check source install` compares it with Source.lock, so this needs to give the same bytes on every machine.
# Needs rustup with Rust 1.88.0 and the target, x86_64-unknown-linux-musl when none is named. Downloads the crates that
# Cargo.lock names.
set -euo pipefail

target=${2:-x86_64-unknown-linux-musl}
cd "$1/rust"

cargo +1.88.0 fetch --locked --target "$target" >&2
commit=$(rustc +1.88.0 -vV | sed -n 's/^commit-hash: //p')
# The first three are paths in the binary that differ between machines: this folder, the crates' source, and Rust's own
# source, which is on the machine only with the component rust-src. The release of the CLI replaces the same ones.
# Then Rust's own linker, because the one of the system differs between machines too.
flags=(
  "--remap-path-prefix=$(cd .. && pwd -P)=/source-core"
  "--remap-path-prefix=$(realpath "${CARGO_HOME:-$HOME/.cargo}")=/cargo"
  "--remap-path-prefix=$(rustc +1.88.0 --print sysroot)/lib/rustlib/src/rust=/rustc/$commit"
  -C strip=symbols -C linker=rust-lld -C linker-flavor=ld.lld
)
# This variable takes the place of RUSTFLAGS, and keeps a path with a space in it whole.
CARGO_ENCODED_RUSTFLAGS=$(IFS=$'\x1f'; printf '%s' "${flags[*]}") CARGO_INCREMENTAL=0 CARGO_TARGET_DIR=target \
  cargo +1.88.0 build --release --locked --offline --bins --target "$target" >&2
echo "$PWD/target/$target/release/checkable-source"
