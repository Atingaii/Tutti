#!/bin/sh
set -eu

[ "$#" -eq 1 ] && [ -n "$1" ] || { echo "Usage: $0 <daemon-directory>" >&2; exit 2; }
mkdir -p "$1"
out=$(cd "$1" && pwd -P)
cd "$(dirname "$0")"
export CGO_ENABLED=0 GOOS=linux GOWORK=off
for arch in arm64 amd64; do
  GOARCH=$arch go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$out/tutti-update-$arch" .
  chmod 755 "$out/tutti-update-$arch"
done
