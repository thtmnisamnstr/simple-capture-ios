#!/bin/bash
# just store-shots: App Store screenshots from the simulator with demo content (docs/PLAN.md M11.3)
# into build/store-shots/{iphone-6.9,ipad-13}/ (git-ignored; never commit them). Needs the debug
# build from `just build`, because the launch-argument router exists only in debug builds.
# Creates the simulators SC_STORE_IPHONE (iPhone 18 Pro Max) and SC_STORE_IPAD (iPad Pro 13-inch
# (M5)) if they are missing and shuts them down at the end. The first shot makes the synthetic
# Library (`-scDemo store`, iOS ADR-086); every shot waits for the app's ready file
# (`StoreShotReady`, written once the screen has drawn), then SC_STORE_SETTLE more seconds.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
IPHONE="${SC_STORE_IPHONE:-sc-store-iphone}"
IPAD="${SC_STORE_IPAD:-sc-store-ipad}"
OUT=build/store-shots
WAIT="${SC_STORE_WAIT:-240}"
SETTLE="${SC_STORE_SETTLE:-3}"
BID=com.simplecapture.desktop
APP=build/dd/Build/Products/Debug-iphonesimulator/SimpleCapture.app

udid() {
  xcrun simctl list devices -j | python3 -I -c '
import json,sys
d=json.load(sys.stdin)["devices"]
print(next((x["udid"] for v in d.values() for x in v if x["name"]==sys.argv[1] and x.get("isAvailable")),""))' "$1"
}

ensure() {
  local name="$1" type="$2" id
  id=$(udid "$name")
  if [ -z "$id" ]; then
    local runtime
    runtime=$(xcrun simctl list runtimes -j | python3 -I -c '
import json,sys
r=[x for x in json.load(sys.stdin)["runtimes"] if x["platform"]=="iOS" and x["isAvailable"]]
print(max(r,key=lambda x:[int(p) for p in x["version"].split(".")])["identifier"] if r else "")')
    [ -n "$runtime" ] || { echo "store-shots: no iOS simulator runtime" >&2; exit 1; }
    id=$(xcrun simctl create "$name" "$type" "$runtime")
    echo "store-shots: created $name" >&2
  fi
  echo "$id"
}

store_size_ok() {
  case "$1:$2" in
    iphone:1320x2868 | iphone:2868x1320 | iphone:1290x2796 | iphone:2796x1290 | iphone:1260x2736 | iphone:2736x1260) return 0 ;;
    ipad:2064x2752 | ipad:2752x2064 | ipad:2048x2732 | ipad:2732x2048) return 0 ;;
  esac
  return 1
}

shoot() {
  local kind="$1" id="$2" dir="$3" file="$4"; shift 4
  local png="build/shots/store-$kind-$file.png" out="$dir/$file.png" data ready w h
  mkdir -p build/shots
  xcrun simctl terminate "$id" "$BID" >/dev/null 2>&1 || true
  data=$(xcrun simctl get_app_container "$id" "$BID" data)
  ready="$data/tmp/store-shot-ready"
  rm -f "$ready"
  xcrun simctl launch "$id" "$BID" "$@" -scStoreShots 1 >/dev/null
  for _ in $(seq 1 $((WAIT * 2))); do
    [ -f "$ready" ] && break
    sleep 0.5
  done
  [ -f "$ready" ] || { echo "store-shots: $kind $file was not ready after ${WAIT}s" >&2; exit 1; }
  sleep "$SETTLE"
  xcrun simctl io "$id" screenshot --type=png "$png" >/dev/null 2>&1
  if sips -g hasAlpha "$png" | grep -q 'hasAlpha: yes'; then
    sips -s format jpeg -s formatOptions best "$png" --out "$png.jpg" >/dev/null
    sips -s format png "$png.jpg" --out "$out" >/dev/null
    rm -f "$png.jpg"
  else
    cp "$png" "$out"
  fi
  rm -f "$png"
  w=$(sips -g pixelWidth "$out" | awk '/pixelWidth/{print $2}')
  h=$(sips -g pixelHeight "$out" | awk '/pixelHeight/{print $2}')
  store_size_ok "$kind" "${w}x${h}" || { echo "store-shots: $out is ${w}x${h}, not a $kind store size" >&2; exit 1; }
  echo "store-shots: $out ${w}x${h}"
}

# 9:41 on a fixed day in the simulator's (the Mac's) time zone; simctl wants UTC with milliseconds.
CLOCK=$(date -u -r "$(date -j -f "%Y-%m-%d %H:%M:%S" "2026-01-13 09:41:00" +%s)" +%Y-%m-%dT%H:%M:%S.000Z)

[ -d "$APP" ] ||
  { echo "store-shots: no debug build; run just build" >&2; exit 1; }

for kind in iphone ipad; do
  if [ "$kind" = iphone ]; then
    name="$IPHONE"; type=com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max; dir="$OUT/iphone-6.9"
  else
    name="$IPAD"; type=com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB; dir="$OUT/ipad-13"
  fi
  id=$(ensure "$name" "$type")
  rm -rf "$dir" && mkdir -p "$dir"
  xcrun simctl boot "$id" 2>/dev/null || true
  xcrun simctl bootstatus "$id" -b >/dev/null
  xcrun simctl status_bar "$id" override --time "$CLOCK" --dataNetwork wifi --wifiMode active \
    --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  xcrun simctl terminate "$id" "$BID" >/dev/null 2>&1 || true
  xcrun simctl install "$id" "$APP"
  if [ "$kind" = iphone ]; then
    pick_title=(); pick_blur=(); made_for=vertical
  else
    pick_title=(-scSelect text:store-title); pick_blur=(-scTool captions); made_for=youtube
  fi
  shoot "$kind" "$id" "$dir" 01-editor -scFresh 1 -scDemo store -scScreen editor -scAppearance light \
    -scSeek 3.1 ${pick_title[@]+"${pick_title[@]}"}
  shoot "$kind" "$id" "$dir" 02-library -scDemo store -scScreen library -scAppearance light
  shoot "$kind" "$id" "$dir" 03-record -scDemo store -scScreen record -scAppearance light
  shoot "$kind" "$id" "$dir" 04-export -scDemo store -scScreen export -scAppearance light \
    -scExportMadeFor "$made_for"
  shoot "$kind" "$id" "$dir" 05-editor-dark -scDemo store -scScreen editor -scAppearance dark \
    -scSeek 10.8 ${pick_blur[@]+"${pick_blur[@]}"}
  xcrun simctl status_bar "$id" clear
  xcrun simctl shutdown "$id"
done
echo "store-shots: $OUT (upload by hand in App Store Connect; never commit)"
