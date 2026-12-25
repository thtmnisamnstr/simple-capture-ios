#!/bin/bash
# just device (owner; CONFIG=Debug adds the Lab): build the release Rust library for the device, generate, build with
# automatic signing for the first connected iPhone or iPad, install and launch.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${CONFIG:-Release}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
PROFILE=release scripts/build-rust.sh all
scripts/gen-xcode.sh
DEV=$(xcrun devicectl list devices --json-output /dev/stdout 2>/dev/null | python3 -I -c '
import json,sys
try: d=json.load(sys.stdin)["result"]["devices"]
except Exception: d=[]
ok=[x for x in d if x.get("connectionProperties",{}).get("tunnelState")!="unavailable" and x.get("hardwareProperties",{}).get("platform")=="iOS"]
print(ok[0]["hardwareProperties"]["udid"] if ok else "")')
[ -n "$DEV" ] || { echo "device: no connected iPhone or iPad (docs/PLAN.md A.2 step 7)" >&2; exit 1; }
xcodebuild build -project app/SimpleCapture.xcodeproj -scheme SimpleCapture -configuration "$CONFIG" \
  -destination "id=$DEV" -derivedDataPath build/dd-device -allowProvisioningUpdates -allowProvisioningDeviceRegistration
APP=build/dd-device/Build/Products/$CONFIG-iphoneos/SimpleCapture.app
xcrun devicectl device install app --device "$DEV" "$APP"
xcrun devicectl device process launch --device "$DEV" com.simplecapture.desktop
