#!/bin/bash
# just store-shots: App Store screenshots from the simulator with demo content (docs/PLAN.md M11.3)
# into build/store-shots/{iphone-6.9,ipad-13}/ (git-ignored; never commit them). Needs the debug
# build from `just build`, because the launch-argument router exists only in debug builds.
# Creates the simulators SC_STORE_IPHONE (iPhone 18 Pro Max) and SC_STORE_IPAD (iPad Pro 13-inch
# (M5)) if they are missing and shuts them down at the end.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
IPHONE="${SC_STORE_IPHONE:-sc-store-iphone}"
IPAD="${SC_STORE_IPAD:-sc-store-ipad}"
OUT=build/store-shots
WAIT="${SC_STORE_WAIT:-30}"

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
  local kind="$1" name="$2" dir="$3" file="$4"; shift 4
  SC_SIM_DEVICE="$name" SC_SHOT_WAIT="$WAIT" scripts/sim.sh shot "store-$kind-$file" "$@" >/dev/null
  local png="build/shots/store-$kind-$file.png" out="$dir/$file.png" w h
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

[ -d build/dd/Build/Products/Debug-iphonesimulator/SimpleCapture.app ] ||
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
  xcrun simctl status_bar "$id" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  shoot "$kind" "$name" "$dir" 01-editor -scFresh 1 -scDemo camera -scScreen editor -scAppearance light -scStoreShots 1
  shoot "$kind" "$name" "$dir" 02-library -scScreen library -scAppearance light -scStoreShots 1
  shoot "$kind" "$name" "$dir" 03-record -scFresh 1 -scScreen record -scAppearance light -scStoreShots 1
  shoot "$kind" "$name" "$dir" 04-export -scFresh 1 -scDemo camera -scScreen export -scAppearance light -scStoreShots 1
  shoot "$kind" "$name" "$dir" 05-editor-dark -scFresh 1 -scDemo camera -scScreen editor -scAppearance dark -scStoreShots 1
  xcrun simctl status_bar "$id" clear
  xcrun simctl shutdown "$id"
done
echo "store-shots: $OUT (upload by hand in App Store Connect; never commit)"
