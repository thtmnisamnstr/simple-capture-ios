#!/bin/bash
# just rust [sim|all|device]: build libsc_mobile.a for the iOS simulator (and the device with
# `all`/`device`), generate the Swift bindings with this workspace's uniffi-bindgen, and assemble
# build/ScMobile.xcframework. Generated files are never edited or committed.
# PROFILE=release builds the release profile (used by `just device` and `just archive`).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-sim}"
PROFILE="${PROFILE:-debug}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$ROOT/rust"
TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/rust/target}"

case "$MODE" in
  sim) TARGETS=(aarch64-apple-ios-sim) ;;
  device) TARGETS=(aarch64-apple-ios) ;;
  all) TARGETS=(aarch64-apple-ios-sim aarch64-apple-ios) ;;
  *) echo "usage: build-rust.sh [sim|device|all]" >&2; exit 2 ;;
esac
"$ROOT/scripts/voice.sh" "$MODE"
export SC_REQUIRE_VOICE=1
CARGO_PROFILE_ARGS=()
[ "$PROFILE" = release ] && CARGO_PROFILE_ARGS=(--release)

for t in "${TARGETS[@]}"; do
  echo "build-rust: cargo build $t ($PROFILE)"
  IPHONEOS_DEPLOYMENT_TARGET=26.0 cargo build --locked -p sc-mobile --lib --target "$t" ${CARGO_PROFILE_ARGS[@]+"${CARGO_PROFILE_ARGS[@]}"}
done

echo "build-rust: uniffi-bindgen"
cargo build --locked -q -p uniffi-bindgen
GEN="$ROOT/build/uniffi"
rm -rf "$GEN" && mkdir -p "$GEN"
LIB="$TARGET_DIR/${TARGETS[0]}/$PROFILE/libsc_mobile.a"
"$TARGET_DIR/debug/uniffi-bindgen" --swift-sources --headers --modulemap \
  --module-name sc_mobileFFI --modulemap-filename module.modulemap --metadata-no-deps \
  "$LIB" "$GEN"

HDR="$ROOT/build/headers"
rm -rf "$HDR" && mkdir -p "$HDR"
cp "$GEN"/*.h "$GEN/module.modulemap" "$HDR/"
mkdir -p "$ROOT/app/Sources/EngineFFI"
rm -f "$ROOT/app/Sources/EngineFFI/"*.swift
cp "$GEN"/*.swift "$ROOT/app/Sources/EngineFFI/"

XCF="$ROOT/build/ScMobile.xcframework"
rm -rf "$XCF"
ARGS=()
for t in "${TARGETS[@]}"; do
  ARGS+=(-library "$TARGET_DIR/$t/$PROFILE/libsc_mobile.a" -headers "$HDR")
done
xcodebuild -create-xcframework "${ARGS[@]}" -output "$XCF" >/dev/null
echo "build-rust: $XCF"
