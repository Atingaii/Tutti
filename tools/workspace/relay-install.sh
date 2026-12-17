#!/bin/bash
# Complete the download and digest check before starting privileged enrollment.
install_tutti_relay() (
  set -euo pipefail
  umask 077
  if [[ $# != 1 || ! $1 =~ ^[a-zA-Z0-9_-]{43}$ ]]; then
    echo 'Copy a fresh install command from Admin > Relays.' >&2
    exit 2
  fi
  if [[ $(uname -s) != Linux || ! -d /run/systemd/system || ! -x /usr/bin/python3 ]]; then
    echo 'This relay requires Linux, systemd and /usr/bin/python3.' >&2
    exit 1
  fi
  local ticket=$1 origin='@WORKSPACE_ORIGIN@' digest='@RELAY_INSTALL_SHA256@' installer
  local -a elevate=()
  if (( EUID )); then
    command -v sudo >/dev/null || { echo 'Use a root shell or install sudo.' >&2; exit 1; }
    elevate=(sudo)
  fi
  installer=$(mktemp)
  trap 'rm -f "$installer"' EXIT
  curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 90 --retry 2 \
    "$origin/workspace/relay-node.py" -o "$installer"
  printf '%s  %s\n' "$digest" "$installer" | sha256sum -c --status - || {
    echo 'Installer verification failed. Retry with the latest command.' >&2
    exit 1
  }
  printf '%s\n' "$ticket" | "${elevate[@]}" /usr/bin/python3 -I "$installer" "$origin"
)
install_tutti_relay "$@"
