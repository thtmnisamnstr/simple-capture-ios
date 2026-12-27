#!/bin/bash
# just doctor: checks the toolchain this repo needs and prints the exact fix for anything missing.
# Creates the simulator device `sc-iphone` when it is missing. Exits non-zero on any problem.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
FAIL=0
ok() { echo "doctor: ok    $*"; }
bad() { echo "doctor: FAIL  $1"; echo "        fix:  $2"; FAIL=1; }
warn() { echo "doctor: WARN  $*"; }

if [ -d "$DEVELOPER_DIR" ] && xcodebuild -version >/dev/null 2>&1; then
  ok "Xcode: $(xcodebuild -version | head -1) at $DEVELOPER_DIR"
else
  bad "Xcode not found at $DEVELOPER_DIR" "sudo xcode-select -s /Applications/Xcode.app/Contents/Developer (docs/PLAN.md A.1 step 3)"
fi

RUNTIME=$(xcrun simctl list runtimes -j 2>/dev/null | python3 -I -c '
import json,sys
rs=[r for r in json.load(sys.stdin)["runtimes"] if r.get("platform")=="iOS" and r.get("isAvailable")
    and any(t.get("productFamily")=="iPhone" for t in r.get("supportedDeviceTypes",[]))]
rs.sort(key=lambda r: ([int(x) for x in r["version"].split(".")], -len(r["identifier"])))
print(rs[-1]["identifier"] if rs else "")')
if [ -n "$RUNTIME" ]; then ok "iOS simulator runtime: $RUNTIME"; else
  bad "no iOS simulator runtime" "xcodebuild -downloadPlatform iOS (docs/PLAN.md A.1 step 4)"; fi

if [ -n "$RUNTIME" ]; then
  if xcrun simctl list devices -j | python3 -I -c '
import json,sys
d=json.load(sys.stdin)["devices"]
sys.exit(0 if any(x["name"]=="sc-iphone" and x.get("isAvailable") for v in d.values() for x in v) else 1)'; then
    ok "simulator device sc-iphone"
  else
    TYPE=$(xcrun simctl list devicetypes -j | python3 -I -c '
import json,sys
ts=[t["identifier"] for t in json.load(sys.stdin)["devicetypes"] if t["name"]=="iPhone 18 Pro"]
print(ts[0] if ts else "")')
    if [ -z "$TYPE" ]; then
      TYPE=$(xcrun simctl list runtimes -j | python3 -I -c '
import json,sys
rt=sys.argv[1]
r=[x for x in json.load(sys.stdin)["runtimes"] if x["identifier"]==rt][0]
import re
ts=[t for t in r.get("supportedDeviceTypes",[]) if t.get("productFamily")=="iPhone"]
def rank(t):
    n=t["name"]; m=re.search(r"iPhone (\d+)", n)
    return (int(m.group(1)) if m else 0, " Pro" in n and "Max" not in n)
ts.sort(key=rank)
print(ts[-1]["identifier"] if ts else "")' "$RUNTIME")
    fi
    if xcrun simctl create sc-iphone "$TYPE" "$RUNTIME" >/dev/null; then ok "created simulator device sc-iphone ($TYPE)"
    else bad "could not create sc-iphone" "xcrun simctl create sc-iphone \"$TYPE\" \"$RUNTIME\""; fi
  fi
fi

command -v xcodegen >/dev/null && ok "xcodegen $(xcodegen --version | awk '{print $2}')" || bad "xcodegen missing" "brew install xcodegen (docs/PLAN.md A.1 step 5)"
command -v just >/dev/null && ok "just" || bad "just missing" "brew install just"
for t in cmake ninja; do
  command -v "$t" >/dev/null && ok "$t (builds text to speech)" || bad "$t missing" "brew install $t"
done
command -v cargo-deny >/dev/null && ok "cargo-deny" || bad "cargo-deny missing" "cargo install --locked cargo-deny@0.22.3"
xcrun --find swift-format >/dev/null 2>&1 && ok "swift-format (Xcode)" || bad "swift-format missing" "install Xcode 27"

INSTALLED=$(cd rust && rustup target list --installed 2>/dev/null)
for t in aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-darwin; do
  grep -qx "$t" <<<"$INSTALLED" && ok "rust target $t" || bad "rust target $t missing" "rustup target add $t"
done

if [ -f engine/Cargo.toml ]; then
  SHA=$(git -C engine rev-parse --short HEAD)
  ok "engine submodule at $SHA"
  if git -C engine merge-base --is-ancestor HEAD origin/main 2>/dev/null; then ok "engine pin is on desktop main"
  elif git -C engine merge-base --is-ancestor HEAD origin/release/0.2 2>/dev/null; then ok "engine pin is on desktop release/0.2 (ADR-088)"
  else warn "engine pin $SHA is not on desktop origin/main (provisional pin; see docs/STATUS.md)"; fi
  [ -f engine/crates/av-apple/Cargo.toml ] && ok "engine has crates/av-apple (D1)" || bad "engine has no crates/av-apple" "task group D1 is not merged: write Blocked: waiting for D1"
else
  bad "engine submodule missing" "git submodule update --init engine"
fi
[ "$FAIL" = 0 ] && echo "doctor: all good" || echo "doctor: problems found"
exit "$FAIL"
