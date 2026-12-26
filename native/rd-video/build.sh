#!/bin/sh
set -eu

dest=${1:?usage: build.sh output-directory}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd -P)
cd "$(dirname "$0")"
rustc --edition=2024 --target wasm32-unknown-unknown --crate-type=cdylib \
  -C opt-level=3 -C panic=abort -C strip=symbols -C link-arg=-zstack-size=16384 \
  lib.rs -o "$dest/rd-video.wasm"
