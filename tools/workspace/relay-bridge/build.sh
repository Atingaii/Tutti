#!/bin/sh
# Build the independent primary relay from its published, pinned source release.
set -eu
if [ "$#" -ne 2 ]; then
  echo "Usage: $0 <dual-origin-0.1.8.tar.gz> <output>" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd -P)
out=$(mkdir -p "$2" && cd "$2" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cp "$1" "$work/base.tar.gz"
cd "$work"
echo '478753f3edb03206e68ace6188080f5cf98570d7cf103dc70cff0d316d807d58  base.tar.gz' | sha256sum -c -
umask 022
tar --no-same-owner -xzf base.tar.gz
python3 "$here/integrate.py" relay-src
cd relay-src
gofmt -w relay/relay.go
cp "$here/PROTOCOL.md" TUTTI-BRIDGE.md
cat >> TUTTI.md <<'DOC'

Modified 2026-12-26 for Tutti primary relay 0.1.8-tutti.1. See
[TUTTI-BRIDGE.md](TUTTI-BRIDGE.md) for negotiation and rollback.
This release includes the integrated changes to relay/relay.go and the
additional relay/workspace.go and relay/workspace_test.go sources.
For the modified relay, use Go 1.27.5 and the following commands.

```sh
export CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local
go mod verify
go test -count=1 ./...
go vet ./...
go build -mod=readonly -trimpath -buildvcs=false -ldflags='-s -w -X main.version=0.1.8-tutti.1' -o tutti-workspace-relay ./cmd/kettu-relay
```
DOC
export CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local
go mod verify
go test -count=1 ./...
go vet ./...
go build -mod=readonly -trimpath -buildvcs=false -ldflags='-s -w -X main.version=0.1.8-tutti.1' \
  -o "$work/tutti-workspace-relay" ./cmd/kettu-relay
tar -C "$work" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$work/relay-source.tar.gz" relay-src
install -m 755 "$work/tutti-workspace-relay" "$out/tutti-workspace-relay"
install -m 644 "$work/relay-source.tar.gz" "$out/relay-source.tar.gz"
install -m 644 "$work/base.tar.gz" "$out/relay-source-0.1.8.tar.gz"
cd "$out"
sha256sum tutti-workspace-relay relay-source.tar.gz relay-source-0.1.8.tar.gz
