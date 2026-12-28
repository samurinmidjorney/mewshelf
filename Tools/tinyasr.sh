#!/bin/sh
# Builds the speech library from Vendor/tinyasr into build/tinyasr/libtinyasr.a for Apple silicon and Intel.
set -e
cd "$(dirname "$0")/.."
out=build/tinyasr
stamp=$(cat Tools/tinyasr.sh Vendor/tinyasr/Cargo.* Vendor/tinyasr/src/*.rs Vendor/tinyasr/src/lid/*.rs | shasum | cut -d' ' -f1)
if [ -f "$out/libtinyasr.a" ] && [ "$(cat "$out/stamp" 2>/dev/null)" = "$stamp" ]; then exit 0; fi
PATH="$HOME/.cargo/bin:$PATH"
if ! command -v cargo > /dev/null || ! command -v rustup > /dev/null; then echo "error: Rust is needed to build dictation, see https://rustup.rs"; exit 1; fi
export MACOSX_DEPLOYMENT_TARGET=26.0
# The library must not carry the paths of the computer it was built on.
export RUSTFLAGS="--remap-path-prefix=$PWD/Vendor/tinyasr=tinyasr --remap-path-prefix=$HOME=home"
build() {
  rustup target list --installed | grep -q "$1" || rustup target add "$1" || return 1
  cargo build --quiet --locked --release --features c-api --manifest-path Vendor/tinyasr/Cargo.toml --target-dir "$out/$1" --target "$1"
}
build x86_64-apple-darwin & other=$!
build aarch64-apple-darwin
wait $other
lipo -create "$out"/x86_64-apple-darwin/x86_64-apple-darwin/release/libtinyasr.a "$out"/aarch64-apple-darwin/aarch64-apple-darwin/release/libtinyasr.a -output "$out/libtinyasr.a"
echo "$stamp" > "$out/stamp"
