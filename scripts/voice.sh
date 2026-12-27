#!/bin/bash
# just voice [sim|device|all|host]: text to speech (ADR-116) from the engine's pinned sources, into
# engine/third_party/out: the voices, and the library for the simulator, the device, both, or this
# Mac's own tests. Made once, and again when engine/third_party/voice changes.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TP="$ROOT/engine/third_party"
case "${1:-host}" in
  sim) PLATS=(ios-sim-arm64) ;;
  device) PLATS=(ios-arm64) ;;
  all) PLATS=(ios-sim-arm64 ios-arm64) ;;
  host) PLATS=(macos-arm64) ;;
  *) echo "usage: voice.sh [sim|device|all|host]" >&2; exit 2 ;;
esac
KEY=$(cat "$TP/lib.sh" "$TP"/voice/* | shasum -a 256 | cut -d' ' -f1)

once() {
  local out=$1; shift
  [ "$(cat "$TP/out/.$out" 2>/dev/null)" = "$KEY" ] && [ -d "$TP/out/$out" ] && return
  "$TP/voice/build.sh" "$@"
  echo "$KEY" >"$TP/out/.$out"
}

once voice model
for p in "${PLATS[@]}"; do
  once "voice-$p" lib "$p"
  rm -rf "$TP/build/voice/$p"
done
echo "voice: ok (${PLATS[*]})"
