#!/bin/sh
# Build the standalone relay in a disposable copy of the upstream 0.1.8 source.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out=$(mkdir -p "$2" && cd "$2" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/relay-src"
cp -R "$1/." "$work/relay-src/"
cd "$work/relay-src"
rm -rf .git
cp "$here"/*.go cmd/kettu-relay/
python3 - <<'PY'
from pathlib import Path
p = Path("cmd/kettu-relay/main.go")
s = p.read_text()
marker = '\tcase config.IP:\n\t\tserver.TLSConfig = &tls.Config{'
assert s.count(marker) == 1
s = s.replace(marker, '''	case config.IP:
		if cfg.AccountMode() && os.Getenv("TUTTI_IP_TLS") == "public" {
			server.TLSConfig = publicIPTLS(ctx, cfg.DataDir, cfg.IP, logf)
			break
		}
		server.TLSConfig = &tls.Config{''')
s = s.replace('if cfg.Mode == config.IP {\n\t\tcert, pin, err :=', 'if cfg.Mode == config.IP && !(cfg.AccountMode() && os.Getenv("TUTTI_IP_TLS") == "public") {\n\t\tcert, pin, err :=')
s = s.replace('logf("self-signed certificate for %s, pin %s", cfg.IP, s.pin)', '''if s.cert == nil {
			logf("using public IP certificate via TLS-ALPN-01 on port 443")
		} else {
			logf("self-signed certificate for %s, pin %s", cfg.IP, s.pin)
		}''')
p.write_text(s)
PY
cat >> TUTTI.md <<'DOC'

The separate IP distribution adds public ACME certificate management on
2026-12-17. It is enabled only with account token mode, KETTU_RELAY_IP and
TUTTI_IP_TLS=public. This opts into the Let's Encrypt subscriber agreement.
Build with the included go.mod using Go 1.27.5 and the commands above.
DOC
export CGO_ENABLED=0
(umask 022; go test -p 1 ./...)
for arch in arm64 amd64; do
  GOOS=linux GOARCH=$arch go build -trimpath -buildvcs=false -ldflags='-s -w -X main.version=0.1.8' -o "$out/tutti-ip-relay-0.1.8-linux-$arch" ./cmd/kettu-relay
done
tar -C "$work" --sort=name --mtime=@0 --owner=0 --group=0 -czf "$out/tutti-ip-relay-source.tar.gz" relay-src
cd "$out"
sha256sum tutti-ip-relay-0.1.8-linux-*
