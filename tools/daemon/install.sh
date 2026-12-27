#!/bin/sh
# Installs the Tutti daemon for this user, without root:
#
#   curl -fsSL https://kettu.sh/install | sh
#
# It downloads the package for this system from Tutti's download service, or from Tutti's GitHub
# releases when that fails, checks it against the checksums from the same place, unpacks it into
# ~/.local/share/kettu/versions/<version> (or ~/.local/share/kettu/versions/current on macOS so
# LaunchAgent permissions stay stable across upgrades), links ~/.local/bin/kettu to it and sets up
# the daemon's service. `kettu update` runs it again for a newer release. Pass options after `sh -s --`:
#
#   --version <version>       Install that release instead of the latest
#   --no-service              Do not set up the service, as in a container; run `kettu run` instead
#   --local-archive <path>    Install from a local package archive verified against KETTU_CHECKSUMS
#
# KETTU_RELEASES_URL names the one place to download releases from, laid out as GitHub's.
# KETTU_CHECKSUMS holds the text of kettu-daemon-sha256sums.txt that the caller has already
# verified; the checksums are then not downloaded, and the package must match them.
# KETTU_PACKAGE_FILE names a pre-downloaded package archive to verify against KETTU_CHECKSUMS and
# install locally without re-downloading; if missing or invalid, it falls back to remote download.
set -eu

downloads=https://download.kettu.sh
github=https://github.com/KettuAI/Kettu/releases
wanted=''
service=1
local_archive=''

say() { printf '%s\n' "$*"; }
fail() {
  printf 'kettu install: %s\n' "$*" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case $1 in
    --version)
      [ $# -ge 2 ] || fail '--version needs a version, such as 0.1.0'
      wanted=$2
      shift 2
      ;;
    --version=*)
      wanted=${1#--version=}
      shift
      ;;
    --no-service)
      service=0
      shift
      ;;
    --local-archive)
      [ $# -ge 2 ] || fail '--local-archive needs a file path'
      local_archive=$2
      shift 2
      ;;
    --local-archive=*)
      local_archive=${1#--local-archive=}
      shift
      ;;
    -h | --help)
      sed -n '2,/^set -eu$/s/^# \{0,1\}//p' "$0" 2>/dev/null || say 'See https://kettu.sh/install'
      exit 0
      ;;
    *) fail "Unknown option $1" ;;
  esac
done
wanted=${wanted#v}
case $wanted in
  '' | [0-9]*.[0-9]*.[0-9]*) ;;
  *) fail "'$wanted' is not a version, such as 0.1.0" ;;
esac
[ -n "${HOME:-}" ] || fail 'HOME is not set'

case $(uname -s) in
  Linux) os=linux ;;
  Darwin) os=darwin ;;
  *) fail 'The Tutti daemon runs on Linux and macOS' ;;
esac
case $(uname -m) in
  x86_64 | amd64) arch=x64 ;;
  aarch64 | arm64) arch=arm64 ;;
  *) fail "The Tutti daemon has no package for $(uname -m) processors" ;;
esac
if [ "$os" = darwin ] && [ "$arch" = x64 ]; then
  # A shell under Rosetta reports x86_64 on Apple silicon.
  if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || true)" = 1 ]; then
    arch=arm64
  else
    fail 'The Tutti daemon runs on Macs with Apple silicon'
  fi
fi
if [ "$os" = linux ]; then
  case $(ldd --version 2>&1 || true) in
    *musl*) fail 'The Tutti daemon needs glibc; systems with musl, such as Alpine, are not supported' ;;
  esac
fi

# 不可达或持续低速的源尽快让位给下一候选源；最后一个源放宽低速门槛但限制重试次数防卡死。
# 仅在实际发起远端下载时要求存在 curl 或 wget，离线机器经 --local-archive / KETTU_PACKAGE_FILE 安装不依赖二者。
download_tool=''
if command -v curl > /dev/null 2>&1; then
  download_tool=curl
  download() {
    if [ "${3:-0}" = 1 ]; then
      curl -fsSL --retry 1 --connect-timeout 10 --speed-limit 16384 --speed-time 15 -o "$2" "$1"
    else
      curl -fsSL --retry 2 --connect-timeout 10 --speed-limit 1024 --speed-time 20 -o "$2" "$1"
    fi
  }
elif command -v wget > /dev/null 2>&1; then
  download_tool=wget
  download() {
    if [ "${3:-0}" = 1 ]; then
      wget -q -T 15 --tries=1 -O "$2" "$1"
    else
      wget -q -T 20 --tries=2 -O "$2" "$1"
    fi
  }
fi
if command -v sha256sum > /dev/null 2>&1; then
  sha256() { sha256sum "$1" | awk '{ print $1 }'; }
elif command -v shasum > /dev/null 2>&1; then
  sha256() { shasum -a 256 "$1" | awk '{ print $1 }'; }
else
  fail 'Checking the download needs sha256sum or shasum'
fi

share=${XDG_DATA_HOME:-}
case $share in
  /*) ;;
  *) share=$HOME/.local/share ;;
esac
versions=$share/kettu/versions
bin=$HOME/.local/bin
link=$bin/kettu
install_lock=$bin/.kettu-install.lock
work=''
target=''
link_work=''
staged=0
keep_replaced=0

keep_installation() {
  keep_replaced=1
  staged=0
}
rollback() {
  staged=0
  if [ -n "$target" ]; then
    rm -rf "$target"
    if [ -e "$work/replaced" ] || [ -L "$work/replaced" ]; then mv "$work/replaced" "$target"; fi
  fi
}
cleanup() {
  if [ "$staged" = 1 ]; then rollback; fi
  if [ -n "$link_work" ]; then rm -rf "$link_work" || true; fi
  if [ "$keep_replaced" = 1 ] && { [ -e "$work/replaced" ] || [ -L "$work/replaced" ]; }; then
    recovery=$versions/.install-recovery.${work##*.}
    if mv "$work" "$recovery"; then work=$recovery; fi
    say "The previous installation is saved in $work/replaced" >&2
  elif [ -n "$work" ]; then
    rm -rf "$work"
  fi
}

# The link identifies the installation even if concurrent shells use different XDG paths.
mkdir -p "$bin" || fail "Could not create $bin; nothing was installed"
if ! mkdir "$install_lock" 2>/dev/null; then
  if [ -d "$install_lock" ]; then
    fail "Another installation is running. If it was interrupted, remove the empty $install_lock directory once the installer has stopped"
  fi
  fail "Could not lock the installation at $install_lock"
fi
finish() {
  status=$?
  set +e
  (set -e; cleanup)
  cleanup_status=$?
  # Offline installers may have a minimal PATH. Only remove an empty lock.
  command -p rmdir "$install_lock" || cleanup_status=1
  if [ "$status" = 0 ]; then status=$cleanup_status; fi
  exit "$status"
}
trap finish EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# A link of ours, or nothing: another program's kettu stays where it is.
previous=''
if [ -L "$link" ]; then
  previous=$(readlink "$link")
  case $previous in
    */../* | */.. | */./* | */.)
      fail "$link links to $previous, not to a Tutti daemon; move it and run this again"
      ;;
    "$versions"/*/bin/kettu)
      previous=${previous%/bin/kettu}
      ;;
    /*/kettu/versions/[0-9]*.[0-9]*.[0-9]*/bin/kettu | /*/kettu/versions/current/bin/kettu)
      # Upgrade in place when an existing Tutti install lives under a different XDG_DATA_HOME.
      previous=${previous%/bin/kettu}
      versions=${previous%/*}
      case $versions in */kettu/versions) ;; *) fail "Unexpected install path $previous" ;; esac
      ;;
    *) fail "$link links to $previous, not to a Tutti daemon; move it and run this again" ;;
  esac
elif [ -e "$link" ]; then
  fail "$link is not the Tutti daemon's; move it and run this again"
fi

mkdir -p "$versions"
# Unpacked beside the versions, so the package moves into place with a rename.
work=$(mktemp -d "$versions/.install.XXXXXX")

file=kettu-daemon-$os-$arch.tar.gz
# Set, even to nothing, the checksums are the caller's, who verified them; an empty list names no
# package, so the install fails instead of falling back to downloaded ones.
given=0
if [ -n "${KETTU_CHECKSUMS+set}" ]; then
  given=1
  printf '%s\n' "$KETTU_CHECKSUMS" > "$work/sums"
fi
expected_checksum() {
  awk -v name="$file" '$2 == name || $2 == "*" name { print $1; exit }' "$work/sums"
}
# 若调用方显式指定 --local-archive 或预下载 KETTU_PACKAGE_FILE，且同时提供了已验签的 KETTU_CHECKSUMS，
# 则优先本地校验并零拷贝解压；显式 --local-archive 绝不回落网络下载，亦绝不跳过 SHA-256 校验。
archive=''
use_local_package() {
  if [ -n "$local_archive" ]; then
    case /$local_archive/ in
      */../*) fail "Unsafe local archive path '$local_archive'; nothing was installed" ;;
    esac
    if [ "$given" = 0 ]; then
      fail '--local-archive requires verified KETTU_CHECKSUMS; nothing was installed'
    fi
    expected=$(expected_checksum)
    if [ -z "$expected" ]; then
      fail "The checksums given list no $file; nothing was installed"
    fi
    if [ -L "$local_archive" ] || [ ! -f "$local_archive" ] || [ ! -r "$local_archive" ]; then
      fail "Local archive $local_archive is missing or not a regular file; nothing was installed"
    fi
    if [ "$(sha256 "$local_archive")" != "$expected" ]; then
      fail "Local archive $local_archive does not match its checksum; nothing was installed"
    fi
    archive=$local_archive
    say "Using verified local package $file"
    return 0
  fi
  [ -n "${KETTU_PACKAGE_FILE:-}" ] || return 1
  if [ "$given" = 0 ]; then
    say 'Ignoring KETTU_PACKAGE_FILE without verified KETTU_CHECKSUMS; falling back to download' >&2
    return 1
  fi
  expected=$(expected_checksum)
  if [ -z "$expected" ]; then
    fail "The checksums given list no $file; nothing was installed"
  fi
  if [ ! -f "$KETTU_PACKAGE_FILE" ] || [ ! -r "$KETTU_PACKAGE_FILE" ]; then
    say "Local package $KETTU_PACKAGE_FILE is missing; falling back to download" >&2
    return 1
  fi
  if [ "$(sha256 "$KETTU_PACKAGE_FILE")" != "$expected" ]; then
    say "Local package $KETTU_PACKAGE_FILE does not match its checksum; falling back to download" >&2
    return 1
  fi
  archive=$KETTU_PACKAGE_FILE
  say "Using verified local package $file"
}
# Downloads the package from one place, and the checksums too unless the caller gave them, and
# checks the package, or sets why not.
fetch() {
  has_fallback=${2:-0}
  releases_base=$1
  while [ "$releases_base" != "${releases_base%/}" ]; do
    releases_base=${releases_base%/}
  done
  if [ -z "$releases_base" ]; then
    why='The release URL has no base'
    return 1
  fi
  if [ -n "$wanted" ]; then
    from=$releases_base/download/v$wanted
  else
    from=$releases_base/latest/download
  fi
  rm -f "$work/$file"
  say "Downloading $file from $releases_base"
  if ! download "$from/$file" "$work/$file" "$has_fallback"; then
    rm -f "$work/$file"
    why="Could not download $from/$file"
    return 1
  fi
  if [ "$given" = 0 ] && ! download "$from/kettu-daemon-sha256sums.txt" "$work/sums" "$has_fallback"; then
    rm -f "$work/$file"
    why="Could not download $from/kettu-daemon-sha256sums.txt"
    return 1
  fi
  expected=$(expected_checksum)
  if [ -z "$expected" ]; then
    rm -f "$work/$file"
    if [ "$given" = 1 ]; then
      why="The checksums given list no $file"
    else
      why="The checksums at $from list no $file"
    fi
    return 1
  fi
  if [ "$(sha256 "$work/$file")" != "$expected" ]; then
    rm -f "$work/$file"
    why="$file from $from does not match its checksum"
    return 1
  fi
  archive=$work/$file
}
why=''
if ! use_local_package; then
  [ -n "$download_tool" ] || fail 'Downloading needs curl or wget'
  if [ -n "${KETTU_RELEASES_URL:-}" ]; then
    fetch "$KETTU_RELEASES_URL" 0 || fail "$why; nothing was installed"
  elif ! fetch "$downloads" 1; then
    say "$why; trying GitHub" >&2
    fetch "$github" 0 || fail "$why; nothing was installed"
  fi
fi

tar -xzf "$archive" -C "$work"
if [ "$archive" = "$work/$file" ]; then rm -f "$work/$file"; fi
package=$work/kettu-daemon-$os-$arch
[ -x "$package/bin/kettu" ] || fail "$file holds no bin/kettu; nothing was installed"
if ! version=$("$package/bin/kettu" --version 2>&1); then
  printf '%s\n' "$version" >&2
  if [ "$os" = linux ]; then say 'The Tutti daemon needs glibc 2.28 or later.' >&2; fi
  fail 'This computer cannot run the Tutti daemon; nothing was installed'
fi
case $version in
  *[!a-zA-Z0-9.+-]* | *..*) fail 'The package reports an invalid version; nothing was installed' ;;
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) fail "The package reports '$version' as its version; nothing was installed" ;;
esac
if [ -n "$wanted" ] && [ "$version" != "$wanted" ]; then
  fail "The package for $wanted reports $version; nothing was installed"
fi

activate() {
  keep_installation
  if ! mv -f "$link_work/link" "$link"; then
    fail "The daemon is installed in $target, but could not update $link. Fix access to $bin and run the installer again"
  fi
  keep_previous=''
  if [ -n "$previous" ] && [ "$previous" != "$target" ]; then
    keep_previous=$previous
  elif [ "$previous" = "$target" ] && [ -d "$work/replaced" ] && [ ! -L "$work/replaced" ]; then
    if [ -n "$previous_version" ] && [ "$previous_version" != "$version" ]; then
      keep_previous=$versions/$previous_version
      if [ "$keep_previous" != "$target" ]; then
        rm -rf "$keep_previous"
        mv "$work/replaced" "$keep_previous"
      else
        keep_previous=''
      fi
    fi
  fi
  # The version before stays, to go back to; older ones go.
  if [ -n "$keep_previous" ]; then
    for dir in "$versions"/*; do
      case $dir in
        "$target" | "$keep_previous") ;;
        *) if [ -d "$dir" ]; then rm -rf "$dir"; fi ;;
      esac
    done
  fi
  keep_replaced=0
}

say_installed() {
  say "Installed the Tutti daemon $version in $target"
  case :$PATH: in
    *:"$bin":*) ;;
    *)
      say "$bin is not on your PATH. Add it in your shell's profile, such as ~/.profile:"
      say "  export PATH=\"\$HOME/.local/bin:\$PATH\""
      ;;
  esac
}

if [ "$os" = darwin ]; then
  # macOS TCC identifies standalone executables by their canonical realpath (resolving symlinks),
  # so keep the active macOS daemon in a real, versionless directory across upgrades.
  target=$versions/current
else
  target=$versions/$version
fi
previous_version=''
if [ -n "$previous" ]; then
  if [ "$previous" = "$versions/current" ]; then
    if [ -x "$previous/bin/kettu" ]; then
      previous_version=$("$previous/bin/kettu" --version 2>/dev/null | sed -n '1p' || true)
    fi
    case $previous_version in
      */* | *..* | *' '* | *'	'*) previous_version='' ;;
      [0-9]*.[0-9]*.[0-9]*) ;;
      *) previous_version='' ;;
    esac
  else
    previous_version=$(basename "$previous")
  fi
fi
link_work=$(mktemp -d "$bin/.kettu-link.XXXXXX") ||
  fail "Could not write in $bin; nothing was installed"
ln -s "$target/bin/kettu" "$link_work/link" ||
  fail "Could not prepare $link; nothing was installed"
before_status=''
if [ "$service" = 1 ] && [ -n "$previous" ] && [ -x "$link" ]; then
  before_status=$("$link" status 2>/dev/null | sed -n '1p' || true)
fi
if [ -e "$target" ] || [ -L "$target" ]; then mv "$target" "$work/replaced"; fi
staged=1
mv "$package" "$target"

if [ "$service" = 1 ]; then
  if [ "$os" = linux ]; then
    # Non-interactive SSH shells often omit the systemd user bus variables even when the user
    # manager is running under /run/user/<uid>.
    if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
      uid=$(id -u 2>/dev/null || true)
      if [ -n "$uid" ] && [ -d "/run/user/$uid" ]; then
        XDG_RUNTIME_DIR="/run/user/$uid"
        export XDG_RUNTIME_DIR
      fi
    fi
    if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "${XDG_RUNTIME_DIR%/}/bus" ]; then
      DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR%/}/bus"
      export DBUS_SESSION_BUS_ADDRESS
    fi
  fi
  # The service can bind to the new package before its install command returns.
  keep_installation
  if "$target/bin/kettu" service install; then
    activate
    say_installed
    say 'Next steps:'
    say '  • Connect from your phone (Linux-only): run `kettu login`, then `kettu pair`.'
    say '  • Connect from Tutti Desktop: open Settings › Computers › Add computer › SSH.'
  else
    after_status=''
    if [ -n "$previous" ]; then
      after_status=$("$target/bin/kettu" status 2>/dev/null | sed -n '1p' || true)
    fi
    # service install may exit non-zero after starting the new service, e.g. when enable-linger fails.
    case $after_status in
      "Tutti daemon $version is running as a service"*)
        if [ "$after_status" != "$before_status" ]; then
          activate
          say_installed
          fail 'The daemon is installed and running, but its service setup reported a warning; see the output above'
        fi
        ;;
    esac
    if [ -n "$previous" ]; then
      rollback
      case $before_status in
        *' is running as a service'*)
          case $after_status in
            *' is running as a service'*) ;;
            *)
              if [ -x "$previous/bin/kettu" ]; then
                "$previous/bin/kettu" service install >/dev/null 2>&1 || true
              fi
              ;;
          esac
          ;;
      esac
      fail "Could not set up the service for $version; kept ${previous_version:-$(basename "$previous")}"
    fi
    activate
    say_installed
    fail 'The daemon is installed, but its service is not set up; run kettu service install again, or kettu run in the foreground'
  fi
else
  activate
  say_installed
  say 'Start it with kettu run, or set up its service with kettu service install.'
fi
