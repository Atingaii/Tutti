#!/bin/sh
# Keep the original hashed files for clients without gzip and for integrity checks.
set -eu
find "$1/assets" -type f -size +16k \( -name '*.js' -o -name '*.css' -o -name '*.wasm' \) \
  -exec sh -ec '
    for file do
      gzip -9nc "$file" > "$file.gz"
      touch -r "$file" "$file.gz"
    done
  ' sh {} +
