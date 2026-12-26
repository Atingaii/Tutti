#!/bin/sh
set -eu

dest=${1:?usage: build.sh output-directory}
mkdir -p "$dest"
dest=$(cd "$dest" && pwd -P)
cd "$(dirname "$0")"
export GOTOOLCHAIN=local GOPROXY=off GOWORK=off CGO_ENABLED=0 GOOS=linux

packages=$(go list -deps -f '{{if not .Standard}}{{.ImportPath}}{{end}}' .)
[ "$packages" = github.com/Atingaii/Tutti/native/account ] || {
  echo "Review the account worker dependencies and their licenses before packaging." >&2
  exit 1
}
root=$(go env GOROOT)
for notice in "$root"/src/vendor/golang.org/x/*/LICENSE; do
  cmp "$root/LICENSE" "$notice" || {
    echo "Review the Go toolchain's bundled license notices before packaging." >&2
    exit 1
  }
done

stage=$(mktemp -d "$dest/.account.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$stage/tutti-account" .
cp "$root/LICENSE" "$stage/GO-LICENSE"
chmod 755 "$stage/tutti-account"
chmod 644 "$stage/GO-LICENSE"
mv "$stage/GO-LICENSE" "$dest/"
mv "$stage/tutti-account" "$dest/"
cd "$dest"
sha256sum tutti-account GO-LICENSE
