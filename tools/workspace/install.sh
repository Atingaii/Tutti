#!/bin/sh
set -eu
umask 077

origin='@WORKSPACE_ORIGIN@'
destination='@WORKSPACE_MIGRATE_TO@'
overlay_hash='@WORKSPACE_DAEMON_SHA256@'
update_key='@WORKSPACE_UPDATE_KEY@'
revision='@WORKSPACE_REVISION@'
version=0.1.63
release=https://github.com/KettuAI/Kettu/releases/download/v$version

fail() {
  printf 'Tutti: %s\n' "$*" >&2
  exit 1
}

step() {
  printf '[%s/6] %s\n' "$1" "$2" >&2
}

step 1 'Checking Linux, CPU and user services...'
[ "$(uname -s)" = Linux ] || fail 'The workspace daemon supports Linux'
[ "$(id -u)" -ne 0 ] || fail 'Run this command as your regular Linux user'
case $(uname -m) in
  x86_64) arch=x64; goarch=amd64 ;;
  aarch64|arm64) arch=arm64; goarch=arm64 ;;
  *) fail 'This Linux CPU architecture is unsupported' ;;
esac
case $origin in
  https://*|http://127.0.0.1:*) ;;
  *) fail 'This installer is missing its workspace origin' ;;
esac
case $overlay_hash in
  ''|*[!0-9a-f]*) fail 'This installer is missing its daemon checksum' ;;
esac
[ "${#overlay_hash}" -eq 64 ] || fail 'Invalid workspace daemon checksum'
for tool in curl openssl sha256sum flock tar systemctl loginctl; do
  command -v "$tool" >/dev/null || fail "Install $tool before joining"
done

target=$HOME/.local/share/tutti
legacy=$HOME/.local/share/kettu-workspace
base=$target
if [ -L "$target" ]; then
  fail "Refusing to install through a symbolic link at $target"
elif [ -L "$legacy" ]; then
  [ "$(readlink "$legacy")" = "$target" ] && [ -d "$target" ] ||
    fail "Unexpected legacy link at $legacy"
elif [ -e "$legacy" ]; then
  [ ! -e "$target" ] || fail "Both $legacy and $target exist. Keep the managed installation separate."
  base=$legacy
fi
if [ -e "$base" ] && [ ! -f "$base/install.lock" ]; then
  fail "Refusing to replace an existing directory at $base"
fi
upgrade=false
automatic=false
bootstrap=false
if [ "$#" -eq 1 ] && [ "$1" = --bootstrap-upgrade ]; then
  bootstrap=true
  [ -n "$update_key" ] && [ ! -e "$base/update-trust" ] || fail 'Use the enrolled update service.'
  set -- --upgrade
fi
if [ "$#" -eq 1 ] && [ "$1" = --auto-upgrade ]; then
  automatic=true
  set -- --upgrade
fi
if [ "$#" -eq 1 ] && [ "$1" = --upgrade ]; then
  upgrade=true
  [ -x "$base/current/bin/kettu" ] && [ -s "$base/data/remote/workspace-account.json" ] ||
    fail 'No managed installation found. Use Add computer to register this computer.'
elif [ "$#" -eq 0 ]; then
  IFS= read -r token || fail 'The computer registration token is missing'
  case $token in
    ''|*[!a-zA-Z0-9_-]*) fail 'Invalid computer registration token' ;;
  esac
  [ "${#token}" -ge 32 ] && [ "${#token}" -le 128 ] || fail 'Invalid computer registration token'
else
  fail 'Create a fresh join command in My computers'
fi

user=$(id -un)
if [ "$(loginctl show-user "$user" -p Linger --value 2>/dev/null || true)" != yes ]; then
  loginctl --no-ask-password enable-linger "$user" ||
    fail "Ask the machine administrator to enable systemd linger for $user, then run the command again"
fi

install -d -m 700 "$base" "$base/releases" "$base/runtime"
exec 9>"$base/install.lock"
flock -n 9 || fail 'Another installation is running. Wait for it to finish.'
if [ -f "$base/.restore-legacy-link" ] && [ "$base" = "$target" ]; then
  [ -L "$legacy" ] || ln -sT "$target" "$legacy"
  rm -f "$base/.restore-legacy-link"
fi
if "$automatic"; then
  [ -n "$update_key" ] && [ "$(head -n 1 "$base/update-trust")" = "$update_key" ] ||
    fail 'This update uses a different signing key.'
  installed=$(tail -n 1 "$base/update-trust")
  [ "$revision" -gt "$installed" ] ||
    { [ -n "$destination" ] && [ "$revision" = "$installed" ]; } || exit 0
fi
if "$upgrade"; then
  "$base/current/node/bin/node" -e '
    const binding = JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"))
    if (binding.origin !== process.argv[2]) process.exit(1)
  ' "$base/data/remote/workspace.json" "$origin" || fail 'This installation belongs to a different workspace.'
fi
migrate=false
if ! "$upgrade"; then destination=; fi
if [ -n "$destination" ]; then
  [ -n "$update_key" ] || fail 'The migration requires a signed installer.'
  if [ -f "$base/update-trust" ]; then
    [ "$(head -n 1 "$base/update-trust")" = "$update_key" ] &&
      [ "$revision" -ge "$(tail -n 1 "$base/update-trust")" ] ||
      fail 'Migration requires the enrolled key and a current release.'
  fi
  migrate=true
fi
work=$(mktemp -d "$base/.install.XXXXXXXX")
rollback=false
cleanup() {
  if "$rollback"; then
    printf '%s\n' 'Restoring the previous workspace service.' >&2
    rm -f "$base/data/remote/workspace.json.trial"
    ln -s "$previous" "$work/restore"
    mv -Tf "$work/restore" "$base/current"
    "$previous/bin/kettu" service install
  fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

get() {
  meter=--silent
  if [ -t 2 ] && [ "${3:-}" = archive ]; then meter=--progress-bar; fi
  curl --fail "$meter" --show-error --location --proto-redir '=https' \
    --retry 1 --connect-timeout 10 --max-time 180 "$1" -o "$2" ||
    fail "Download failed for ${1##*/}. Check your network and proxy settings."
}

get_archive() {
  helper=$base/current/daemon/tutti-update-$goarch
  if "$upgrade" && [ ! -t 2 ] && [ -f "$helper" ] && [ ! -L "$helper" ] &&
     [ -O "$helper" ] && [ -x "$helper" ] &&
     [ -z "${CURL_HOME:-}" ] && [ ! -f "$HOME/.curlrc" ] && [ ! -f "${XDG_CONFIG_HOME:-$HOME/.config}/curlrc" ]; then
    case $(stat -c %a "$helper" 2>/dev/null || true) in
      700|750|755)
        "$helper" archive "$1" "$3" "$2" && return 0
        case $? in
          78|126|127) ;;
          *) fail "Download or verification failed for ${1##*/}." ;;
        esac ;;
    esac
  fi
  get "$1" "$2" archive
  printf '%s  %s\n' "$3" "$2" | sha256sum -c >/dev/null
}

verify_release_file() {
  name=$1
  printf '%s\n' "$name" >"$work/message"
  cat "$work/$name" >>"$work/message"
  openssl base64 -d -A -in "$work/$name.sig" -out "$work/signature"
  openssl pkeyutl -verify -pubin -inkey "$work/release.pem" -rawin \
    -in "$work/message" -sigfile "$work/signature" >/dev/null ||
    fail "The official signature of $name is invalid"
}

official=$base/runtime/$version
step 2 "Preparing Tutti $version for Linux $arch..."
if [ ! -x "$official/node/bin/node" ]; then
  cat >"$work/release.pem" <<'KEY'
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAmbjyfCLJHNberjr8TWr/k/YbSXQTTchNtEYaGqfS21I=
-----END PUBLIC KEY-----
KEY
  checksums=kettu-daemon-sha256sums.txt
  get "$release/$checksums" "$work/$checksums"
  get "$release/$checksums.sig" "$work/$checksums.sig"
  verify_release_file "$checksums"
  archive=kettu-daemon-linux-$arch.tar.gz
  sum=$(awk -v archive="$archive" '$NF == archive || $NF == "*" archive {print $1}' "$work/$checksums")
  [ "${#sum}" -eq 64 ] || fail "The official release does not list $archive"
  runtime_archive=${KETTU_PACKAGE_FILE:-}
  if [ -z "$runtime_archive" ] || [ ! -r "$runtime_archive" ]; then
    runtime_archive=$work/$archive
    get_archive "$release/$archive" "$runtime_archive" "$sum"
  else
    printf '%s  %s\n' "$sum" "$runtime_archive" | sha256sum -c >/dev/null
  fi
  printf '      Verifying and unpacking the signed release...\n' >&2
  mkdir "$work/runtime"
  tar -xzf "$runtime_archive" --strip-components=1 -C "$work/runtime"
  [ "$("$work/runtime/bin/kettu" --version)" = "$version" ] || fail 'The official runtime version differs'
  mv -T "$work/runtime" "$official"
else
  printf '      Reusing the installed runtime.\n' >&2
fi

step 3 'Preparing the workspace package...'
package=$base/releases/$overlay_hash
if [ ! -x "$package/bin/kettu" ]; then
  get_archive "$origin/workspace/daemon-$overlay_hash.tar.gz" "$work/daemon.tar.gz" "$overlay_hash"
  mkdir "$work/package"
  tar -xzf "$work/daemon.tar.gz" -C "$work/package"
  for name in node helpers viewers; do
    ln -s "../../runtime/$version/$name" "$work/package/$name"
  done
  ln -s "../../../runtime/$version/daemon/node_modules" "$work/package/daemon/node_modules"
  mv "$work/package" "$package"
else
  printf '      Reusing the installed package.\n' >&2
fi

export KETTU_DAEMON_DATA="$base/data"
export NODE_USE_SYSTEM_CA=1
if "$upgrade"; then
  step 4 'Keeping the existing account and computer identity.'
else
  step 4 "Registering this computer with $origin..."
  printf '%s\n' "$token" | "$package/bin/kettu" workspace-enroll "$origin"
  unset token
fi
step 5 'Starting the background service...'
previous=$(readlink "$base/current" 2>/dev/null || true)
if "$migrate" || [ "$base" = "$legacy" ] || [ "$previous" != "$package" ] ||
  ! "$package/bin/kettu" status | grep -q ' is running as a service '; then
  if "$automatic" || "$bootstrap"; then
    # Only the enrolled signed updater can hand off a running turn. Domain changes,
    # legacy installs and older hosts still require a completely idle computer.
    export TUTTI_WORKSPACE_PLAN="$work/checked-plan"
    set -- --wait-idle
    unset TUTTI_WORKSPACE_RESUME_REVISION
    if "$automatic" && ! "$migrate" && [ "$base" = "$target" ]; then
      set -- "$@" --resume-safe
      export TUTTI_WORKSPACE_RESUME_REVISION="$revision"
    fi
    "$package/node/bin/node" "$package/daemon/workspace-update.cjs" "$@" || {
      status=$?
      if [ "$status" -eq 75 ]; then exit 0; fi
      exit "$status"
    }
  fi
  # Keep absolute session paths, the previous unit and the rollback release usable.
  # Move only after verifying the package and the account, under the same install lock.
  if [ "$base" = "$legacy" ]; then
    : >"$base/.restore-legacy-link"
    mv -Tn "$legacy" "$target"
    [ ! -e "$legacy" ] || fail "Cannot move the workspace to $target"
    if ! ln -sT "$target" "$legacy"; then
      mv -Tn "$target" "$legacy"
      fail "Could not retain the legacy path at $legacy"
    fi
    base=$target
    rm -f "$base/.restore-legacy-link"
    package=$base/releases/$overlay_hash
    export KETTU_DAEMON_DATA="$base/data"
  fi
  if "$automatic" || "$bootstrap"; then
    export TUTTI_WORKSPACE_CHECKED="$(cat "$work/checked-plan")"
    [ "${#TUTTI_WORKSPACE_CHECKED}" -eq 64 ] || fail "Missing restart checkpoint"
    unset TUTTI_WORKSPACE_PLAN
  fi
  if "$migrate"; then
    printf 'Checking the signed release at %s...\n' "$destination" >&2
    "$package/node/bin/node" "$package/daemon/workspace-update.cjs" --prepare-migration \
      "$origin" "$destination" "$revision" "$update_key" "$work/new-binding"
    if { "$automatic" || "$bootstrap"; } && ! "$package/node/bin/node" "$package/daemon/workspace-update.cjs" --idle; then
      rm -f "$base/data/remote/workspace.json.trial"
      exit 0
    fi
  fi
  if "$upgrade" && [ -x "$previous/bin/kettu" ]; then rollback=true; fi
  guard=0
  if "$automatic" || "$bootstrap"; then
    guard=1
  elif "$upgrade" && ! "$migrate" && [ "$base" = "$target" ] &&
       [ -n "$update_key" ] && [ -f "$base/update-trust" ] &&
       [ "$(head -n 1 "$base/update-trust")" = "$update_key" ] &&
       [ "$revision" -gt "$(tail -n 1 "$base/update-trust")" ] &&
       [ -n "$previous" ] && [ ! -e "$base/.restore-legacy-link" ]; then
    # The enrolled updater uses --upgrade for an explicitly confirmed busy restart.
    # Re-evaluate each turn inside the install lock, just before the service stops.
    guard=forced
    unset TUTTI_WORKSPACE_CHECKED
    export TUTTI_WORKSPACE_RESUME_REVISION="$revision"
  fi
  TUTTI_WORKSPACE_GUARD=$guard "$package/bin/kettu" service install || {
    status=$?
    if [ "$guard" != 0 ] && [ "$status" -eq 75 ]; then
      # No restart was attempted. A rollback would kill the newly arrived work.
      rollback=false
      if "$migrate"; then rm -f "$base/data/remote/workspace.json.trial"; fi
      exit 0
    fi
    fail 'Could not start the new service.'
  }
fi

install -d "$HOME/.local/bin"
cat >"$work/kettu-workspace" <<'LAUNCHER'
#!/bin/sh
export KETTU_DAEMON_DATA="$HOME/.local/share/tutti/data"
exec "$HOME/.local/share/tutti/current/bin/kettu" "$@"
LAUNCHER
chmod 700 "$work/kettu-workspace"
ln -s "$package" "$work/current"
mv -Tf "$work/current" "$base/current"
mv -f "$work/kettu-workspace" "$HOME/.local/bin/kettu-workspace"
if [ ! -e "$HOME/.local/bin/tutti-workspace" ] && [ ! -L "$HOME/.local/bin/tutti-workspace" ]; then
  ln -s kettu-workspace "$HOME/.local/bin/tutti-workspace"
fi

install_updater() {
  [ -n "$update_key" ] || return 0
  export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
  units=${XDG_CONFIG_HOME:-"$HOME/.config"}/systemd/user
  mkdir -p "$units"
  printf '%s\n%s\n' "$update_key" "$revision" >"$work/update-trust"
  cat >"$work/update.service" <<'UNIT'
[Unit]
Description=Check for signed Tutti workspace releases
ConditionPathExists=%h/.local/share/tutti/data/remote/workspace-account.json

[Service]
Type=oneshot
ExecStart="%h/.local/share/tutti/current/node/bin/node" "%h/.local/share/tutti/current/daemon/workspace-update.cjs"
Nice=15
UMask=0077
TimeoutStartSec=15min
UNIT
  cat >"$work/update.timer" <<'UNIT'
[Unit]
Description=Periodically check for signed Tutti releases

[Timer]
OnActiveSec=2min
OnUnitActiveSec=1h
RandomizedDelaySec=3min

[Install]
WantedBy=timers.target
UNIT
  install -m 600 "$work/update.service" "$units/kettu-workspace-update.service"
  install -m 600 "$work/update.timer" "$units/kettu-workspace-update.timer"
  systemctl --user daemon-reload
  systemctl --user enable --now kettu-workspace-update.timer
  mv -f "$work/update-trust" "$base/update-trust"
}

step 6 'Waiting for the computer to come online...'
for delay in 0 1 2 3 4 5 5 5 5; do
  sleep "$delay"
  if "$package/node/bin/node" "$package/daemon/workspace-update.cjs" --connected "${destination:-$origin}" 2>/dev/null; then
    if "$migrate"; then
      mv -f "$work/new-binding" "$base/data/remote/workspace.json"
      printf 'Workspace moved to %s.\n' "$destination"
    fi
    rollback=false
    install_updater
    # Keep the active build and one rollback. Only prune managed, hash-named packages.
    for old in "$base"/releases/*; do
      [ "$old" != "$package" ] && [ "$old" != "$previous" ] || continue
      name=${old##*/}
      case "$name" in *[!0-9a-f]*) continue ;; esac
      [ "${#name}" -eq 64 ] && [ ! -L "$old" ] && [ -f "$old/daemon/workspace-update.cjs" ] &&
        [ -L "$old/node" ] && [ -f "$old/bin/kettu" ] || continue
      rm -rf -- "$old" || printf 'Could not prune previous build.\n' >&2
    done
    printf '%s\n' 'Computer online. Return to your Tutti workspace.'
    exit 0
  fi
done
if "$rollback"; then fail 'The updated workspace did not connect.'; fi
install_updater
printf '%s\n' 'Registered but still offline. The service will keep retrying.' \
  'Check your network and service proxy settings, then run ~/.local/bin/tutti-workspace relay.' >&2
exit 1
