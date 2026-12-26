#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  printf '%s\n' 'Usage: tools/workspace/pack.sh <origin> <web-root>' >&2
  exit 2
fi

origin=$1
target=$2
destination=${TUTTI_WORKSPACE_MIGRATE_TO:-}
node --input-type=module - "$origin" "$destination" <<'JS'
const text = process.argv[2]
const url = URL.parse(text)
if (
  url?.origin !== text ||
  !/^https?:\/\/[a-z0-9.-]+(?::[0-9]{1,5})?$/.test(text) ||
  (url.protocol !== 'https:' && url.hostname !== '127.0.0.1')
) {
  throw new Error('Specify an HTTPS origin or an HTTP loopback origin')
}
const destination = process.argv[3]
if (destination && (url.protocol !== 'https:' || destination === text ||
  !/^https:\/\/[a-z0-9.-]+(?::[0-9]{1,5})?$/.test(destination) ||
  URL.parse(destination)?.origin !== destination)) {
  throw new Error('Migration requires two distinct HTTPS origins')
}
JS

cd "$(dirname "$0")/../.."
if [ -d out/web-workspace ]; then
  # Check the final bytes, including preload links and their integrity attributes.
  if ! head -c 1024 out/web-workspace/index.html | LC_ALL=C grep -Eiq '<meta charset="UTF-8"[[:space:]]*/?>'; then
    echo 'The workspace must declare UTF-8 within the first 1024 bytes of index.html.' >&2
    exit 1
  fi
fi
mkdir -p "$target"
target=$(cd "$target" && pwd -P)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$work/bin" "$work/daemon" "$target/workspace"
install -m 755 tools/daemon/kettu.sh "$work/bin/kettu"
cp -R out/daemon/. "$work/daemon/"
install -m 644 tools/usage/update-prices.mjs "$work/daemon/update-prices.mjs"
case "${TUTTI_WORKSPACE_GO_HELPERS:-0}" in
  1)
    export CGO_ENABLED=0 GOTOOLCHAIN=local GOWORK=off
    for helper in usage workspace-update relay; do
      sh "native/$helper/build.sh" "$work/daemon"
    done
    install -m 644 "$(go env GOROOT)/LICENSE" "$work/daemon/LICENSE-Go"
    ;;
  0) ;;
  *) echo 'Set TUTTI_WORKSPACE_GO_HELPERS to 0 or 1' >&2; exit 2 ;;
esac

# Put optional native modules beside daemon/, leaving the official node-pty symlink intact.
set -- bin daemon
if [ -d "$work/daemon/workspace-runtime" ]; then
  mv "$work/daemon/workspace-runtime" "$work/node_modules"
  set -- "$@" node_modules
fi
tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$work/daemon.tar.gz" -C "$work" "$@"
hash=$(sha256sum "$work/daemon.tar.gz" | cut -d ' ' -f1)
install -m 644 "$work/daemon.tar.gz" "$target/workspace/daemon-$hash.tar.gz"
key=${TUTTI_WORKSPACE_SIGNING_KEY:-${KETTU_WORKSPACE_SIGNING_KEY:-}}
if [ -n "$destination" ] && [ -z "$key" ]; then
  echo 'Migration requires a signed release' >&2
  exit 1
fi
public=
signing_openssl() {
  if [ "${TUTTI_WORKSPACE_SIGN_AS_ROOT:-${KETTU_WORKSPACE_SIGN_AS_ROOT:-}}" = 1 ]; then
    sudo -n openssl "$@"
  else
    openssl "$@"
  fi
}
if [ -n "$key" ]; then
  test -f "$work/daemon/workspace-update.cjs"
  signing_openssl pkey -in "$key" -pubout -outform DER >"$work/public.der"
  public=$(openssl base64 -A -in "$work/public.der")
  case "$public" in MCowBQYDK2VwAyEA*) ;; *) echo 'Use an Ed25519 signing key' >&2; exit 1 ;; esac
fi
revision=${TUTTI_WORKSPACE_REVISION:-$(date +%s)}
case "$revision" in ''|*[!0-9]*) exit 2 ;; esac
sed -e "s|@WORKSPACE_ORIGIN@|$origin|" -e "s|@WORKSPACE_MIGRATE_TO@|$destination|" -e "s|@WORKSPACE_DAEMON_SHA256@|$hash|" \
  -e "s|@WORKSPACE_UPDATE_KEY@|$public|" -e "s|@WORKSPACE_REVISION@|$revision|" \
  tools/workspace/install.sh >"$work/install.sh"
if [ -n "$key" ]; then
  signing_openssl pkeyutl -sign -rawin -inkey "$key" -in "$work/install.sh" >"$work/signature"
  openssl pkeyutl -verify -rawin -pubin -keyform DER -inkey "$work/public.der" \
    -in "$work/install.sh" -sigfile "$work/signature" >/dev/null
  install -m 644 "$work/signature" "$target/workspace/install.sh.sig"
fi
install -m 644 "$work/install.sh" "$target/workspace/install.sh"
install -m 644 tools/workspace/relay-node.py "$target/workspace/relay-node.py"
installer_sha=$(sha256sum tools/workspace/relay-node.py | cut -d ' ' -f1)
sed -e "s|@WORKSPACE_ORIGIN@|$origin|" -e "s|@RELAY_INSTALL_SHA256@|$installer_sha|" \
  tools/workspace/relay-install.sh >"$work/relay.sh"
install -m 644 "$work/relay.sh" "$target/workspace/relay.sh"
if [ -d out/web-workspace ]; then
  # Vite can preserve private build permissions on the manifest and viewer.
  # Normalize only the staged public tree, never the build or signing files.
  cp -R out/web-workspace "$work/web"
  node tools/workspace/precompress.mjs "$work/web"
  chmod -R u=rwX,go=rX "$work/web"
  cp -Rp "$work/web/." "$target/"
fi
printf '%s\n' "$target/workspace/daemon-$hash.tar.gz"
