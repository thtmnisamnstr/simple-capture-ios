#!/bin/bash
# just gen: copy engine/assets/fonts into build/fonts, then generate the Xcode project.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ -d build/ScMobile.xcframework ] || { echo "gen: build/ScMobile.xcframework is missing; run just rust first" >&2; exit 1; }
rm -rf build/fonts && mkdir -p build/fonts
cp engine/assets/fonts/* build/fonts/
xcodegen generate --quiet --spec app/project.yml --project app
echo "gen: app/SimpleCapture.xcodeproj"
