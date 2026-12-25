#!/bin/sh
set -eu

dest=${1:?usage: build.sh output-directory}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd)
cd "$(dirname "$0")"
export CGO_ENABLED=0 GOOS=linux GOWORK=off
for arch in arm64 amd64; do
  GOARCH=$arch go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$dest/tutti-usage-$arch" .
  chmod 755 "$dest/tutti-usage-$arch"
done
