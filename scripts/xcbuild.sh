#!/bin/bash
# xcodebuild wrapper: build | test | test-unit | test-ui on the sc-iphone simulator, headless,
# derived data in build/dd. Extra args after the mode go to xcodebuild (e.g. -only-testing:...).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MODE="${1:-build}"; shift || true
DEV="${SC_SIM_DEVICE:-sc-iphone}"
UDID=$(xcrun simctl list devices -j | python3 -I -c '
import json,sys
name=sys.argv[1]
d=json.load(sys.stdin)["devices"]
print(next((x["udid"] for v in d.values() for x in v if x["name"]==name and x.get("isAvailable")),""))' "$DEV")
[ -n "$UDID" ] || { echo "xcbuild: no simulator named $DEV; run just doctor" >&2; exit 1; }
COMMON=(-project app/SimpleCapture.xcodeproj -scheme SimpleCapture -configuration Debug
  -destination "id=$UDID" -derivedDataPath build/dd -skipPackagePluginValidation)
LOG="build/xcodebuild-$MODE.log"
mkdir -p build
run() {
  if xcodebuild "$@" >"$LOG" 2>&1; then
    { grep -E 'Executed [0-9]+ tests?|Test run with|\*\* (BUILD|TEST) SUCCEEDED' "$LOG" | tail -4; } || true
  else
    # Test failures first: the network framework logs many harmless "setsockopt failed" lines
    # that would otherwise fill the 60 lines and hide them.
    { grep -E '✘ Test .*(issue|failed)|Test Case .*failed|Restarting after|Fatal error|\*\* TEST FAILED' "$LOG" \
      | head -40; } || true
    { grep -E 'error:|failed|FAILED|XCTAssert|Fatal|crash' "$LOG" \
      | grep -vE '^\s*$|nw_|boringssl|setsockopt|undecodable' | head -60; } || true
    # A compiler crash prints a stack dump naming the file and declaration it was working on.
    grep -E -A3 'Stack dump:|While (emitting|evaluating|type-checking|generating|silgen)|Compiling .*\.swift' "$LOG" \
      | grep -E 'Stack dump|While |\.swift|Program arguments' | grep -v '^\s*$' | tail -40 || true
    echo "xcbuild: $MODE failed (full log: $LOG)" >&2
    exit 1
  fi
}
case "$MODE" in
  build) run build "${COMMON[@]}" "$@" ;;
  test) run test "${COMMON[@]}" "$@" ;;
  test-unit) run test "${COMMON[@]}" -only-testing:SimpleCaptureTests "$@" ;;
  test-ui) run test "${COMMON[@]}" -only-testing:SimpleCaptureUITests "$@" ;;
  *) echo "usage: xcbuild.sh build|test|test-unit|test-ui" >&2; exit 2 ;;
esac
