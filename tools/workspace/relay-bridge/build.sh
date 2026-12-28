#!/bin/sh
# Build the independent primary relay from its published, pinned source release.
set -eu
if [ "$#" -ne 3 ]; then
  echo "Usage: $0 <dual-origin-0.1.8.tar.gz> <relay-0.1.10.tar.gz> <output>" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd -P)
out=$(mkdir -p "$3" && cd "$3" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

cp "$1" "$work/base.tar.gz"
cp "$2" "$work/upstream.tar.gz"
cd "$work"
echo '478753f3edb03206e68ace6188080f5cf98570d7cf103dc70cff0d316d807d58  base.tar.gz' | sha256sum -c -
echo '3449fe1f9b7b98b91835b08d01913441cd401b98092d4a38d19f4dc89ceb61f3  upstream.tar.gz' | sha256sum -c -
umask 022
mkdir relay-src
tar --no-same-owner --strip-components=1 -C relay-src -xzf upstream.tar.gz
# Only the dual-origin configuration is carried forward. Its upstream base is unchanged.
echo '23e85668375bbf60ce3a335019093b1b916f1b0ec2a0a437fba65fadb6fddcb8  relay-src/internal/config/config.go' | sha256sum -c -
tar --no-same-owner -xzf base.tar.gz relay-src/internal/config/config.go relay-src/internal/config/origin_alias_test.go relay-src/TUTTI.md
python3 "$here/integrate.py" relay-src
cd relay-src
gofmt -w relay/relay.go
cp "$here/PROTOCOL.md" TUTTI-BRIDGE.md
sed -i 's/0\.1\.8/0.1.10/g' TUTTI.md
cat >> TUTTI.md <<'DOC'

Modified 2026-12-28 for Tutti primary relay 0.1.10-tutti.1. Source revision
https://github.com/KettuAI/relay/tree/95b796523afe5ce1fbd9c5c73e9744fef05158f9
with the original Tutti dual-origin configuration and tests retained. See
[TUTTI-BRIDGE.md](TUTTI-BRIDGE.md) for negotiation and rollback.
This release includes the integrated changes to relay/relay.go and the
additional relay/workspace.go and relay/workspace_test.go sources.
For the modified relay, use Go 1.27.5 and the following commands.

```sh
export CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local
go mod verify
go test -count=1 ./...
go vet ./...
go build -mod=readonly -trimpath -buildvcs=false -ldflags='-s -w -X main.version=0.1.10-tutti.1' -o tutti-workspace-relay ./cmd/kettu-relay
```
DOC
export CGO_ENABLED=0 GOWORK=off GOTOOLCHAIN=local
go mod verify
go test -count=1 ./...
go vet ./...
go build -mod=readonly -trimpath -buildvcs=false -ldflags='-s -w -X main.version=0.1.10-tutti.1' \
  -o "$work/tutti-workspace-relay" ./cmd/kettu-relay
tar -C "$work" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$work/relay-source.tar.gz" relay-src
install -m 755 "$work/tutti-workspace-relay" "$out/tutti-workspace-relay"
install -m 644 "$work/relay-source.tar.gz" "$out/relay-source.tar.gz"
install -m 644 "$work/base.tar.gz" "$out/relay-source-0.1.8.tar.gz"
cd "$out"
sha256sum tutti-workspace-relay relay-source.tar.gz relay-source-0.1.8.tar.gz
