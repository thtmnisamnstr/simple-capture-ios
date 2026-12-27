#!/bin/bash
# just gen: copy the engine's fonts and voices into build/, then generate the Xcode project.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ -d build/ScMobile.xcframework ] || { echo "gen: build/ScMobile.xcframework is missing; run just rust first" >&2; exit 1; }
rm -rf build/fonts && mkdir -p build/fonts
cp engine/assets/fonts/* build/fonts/
[ -s engine/third_party/out/voice/model.onnx ] || { echo "gen: the voices are missing; run just rust first" >&2; exit 1; }
rm -rf build/voice
cp -cR engine/third_party/out/voice build/voice
xcodegen generate --quiet --spec app/project.yml --project app
echo "gen: app/SimpleCapture.xcodeproj"
