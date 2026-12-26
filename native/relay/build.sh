#!/bin/sh
set -eu

[ "$#" -eq 1 ] && [ -n "$1" ] || { echo "Usage: $0 <daemon-directory>" >&2; exit 2; }
mkdir -p "$1"
out=$(cd "$1" && pwd -P)
cd "$(dirname "$0")"
export CGO_ENABLED=0 GOOS=linux GOWORK=off
module=github.com/coder/websocket
for arch in arm64 amd64; do
  deps=$(GOARCH=$arch go list -mod=readonly -deps -f '{{if and .Module (not .Module.Main)}}{{.Module.Path}}{{end}}' .)
  [ "$(printf '%s\n' "$deps" | sort -u)" = "$module" ] || {
    echo 'Review the relay dependencies and their licenses before packaging.' >&2
    exit 1
  }
  cmp "$(go list -mod=readonly -m -f '{{.Dir}}' "$module")/LICENSE.txt" LICENSE-coder-websocket
  GOARCH=$arch go build -mod=readonly -trimpath -buildvcs=false -ldflags='-s -w' -o "$out/tutti-relay-$arch" .
  chmod 755 "$out/tutti-relay-$arch"
done
install -m 0644 LICENSE-coder-websocket "$out/LICENSE-coder-websocket"
