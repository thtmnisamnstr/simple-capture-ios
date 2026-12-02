#!/bin/bash
# sim.sh run [ARGS...] | shot NAME [ARGS...]: boots sc-iphone headless (never opens Simulator.app),
# installs the last built app, launches it with launch arguments and, for `shot`, waits for the
# screen to settle and saves build/shots/NAME.png.
# SC_SIM_DEVICE=<name> picks another simulator device (for size checks).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MODE="$1"; shift
NAME=""
if [ "$MODE" = shot ]; then NAME="$1"; shift; fi
DEV="${SC_SIM_DEVICE:-sc-iphone}"
UDID=$(xcrun simctl list devices -j | python3 -I -c '
import json,sys
name=sys.argv[1]
d=json.load(sys.stdin)["devices"]
print(next((x["udid"] for v in d.values() for x in v if x["name"]==name and x.get("isAvailable")),""))' "$DEV")
[ -n "$UDID" ] || { echo "sim: no simulator named $DEV" >&2; exit 1; }
STATE=$(xcrun simctl list devices -j | python3 -I -c '
import json,sys
u=sys.argv[1]
d=json.load(sys.stdin)["devices"]
print(next((x["state"] for v in d.values() for x in v if x["udid"]==u),""))' "$UDID")
[ "$STATE" = Booted ] || { xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b >/dev/null; }
APP=build/dd/Build/Products/Debug-iphonesimulator/SimpleCapture.app
[ -d "$APP" ] || { echo "sim: $APP missing; run just build" >&2; exit 1; }
BID=com.simplecapture.desktop
xcrun simctl terminate "$UDID" "$BID" >/dev/null 2>&1 || true
xcrun simctl install "$UDID" "$APP"
xcrun simctl launch "$UDID" "$BID" "$@" >/dev/null
if [ "$MODE" = shot ]; then
  mkdir -p build/shots
  sleep "${SC_SHOT_WAIT:-4}"
  xcrun simctl io "$UDID" screenshot --type=png "build/shots/$NAME.png" >/dev/null 2>&1
  echo "sim: build/shots/$NAME.png"
fi
