#!/usr/bin/env bash
# Runs the session benches on an iOS simulator and prints what they measured.
#
#   tools/bench.sh [simulator id] [all|scroll|stream|memory|idle|code|open|home|usage|hand|live|busy]
#
# Builds the Debug app, installs it on the simulator (the booted one by default), launches it with
# -KettuBench, which opens the panel gallery's main session on the generated thread, scrolls it and
# streams a turn into it, with memory reads the app's footprint as it opens 20 sessions, with idle
# times the main thread in an idle session, with code streams a long code block and counts its
# parses, with open opens sessions the device saved, with home keeps Home with a few hundred
# sessions still and scrolls it, with usage does so with Usage's statistics, with hand times the
# thread for 20 s while you scroll it, with live does so while a turn is written, or with busy
# scrolls it while the home bench's sessions work, then prints Documents/bench/latest.json from the
# app's container.
set -euo pipefail
cd "$(dirname "$0")/.."

device=${1:-}
which=${2:-all}
if [ -z "$device" ]; then
  device=$(xcrun simctl list devices booted | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -1 || true)
fi
if [ -z "$device" ]; then
  echo "No simulator is booted; boot one or pass its id." >&2
  exit 1
fi

xcodebuild -project Kettu.xcodeproj -scheme Kettu -configuration Debug -destination "id=$device" \
  -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO build -quiet
xcrun simctl install "$device" build/dd/Build/Products/Debug-iphonesimulator/Kettu.app

results="$(xcrun simctl get_app_container "$device" sh.kettu.ios data)/Documents/bench/latest.json"
rm -f "$results"
xcrun simctl launch --terminate-running-process "$device" sh.kettu.ios \
  -KettuBench "$which" -localNetworkNoteShown YES >/dev/null

# The scroll takes about a minute, the streamed turn about 20 s, the memory bench about 2 min, the
# idle one about 40 s, the code one about 20 s, the open one about a minute, the home one about 40 s
# and the usage one about 30 s.
for _ in $(seq 1 600); do
  [ -f "$results" ] && break
  sleep 1
done
xcrun simctl terminate "$device" sh.kettu.ios >/dev/null 2>&1 || true
if [ ! -f "$results" ]; then
  echo "The bench wrote no results in 10 minutes." >&2
  exit 1
fi
cat "$results"
