#!/bin/bash
# just archive | just export-ipa (M11.4). Uploading is an owner step.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
case "${1:-archive}" in
  archive)
    PROFILE=release scripts/build-rust.sh all
    scripts/gen-xcode.sh
    xcodebuild archive -project app/SimpleCapture.xcodeproj -scheme SimpleCapture -configuration Release \
      -destination 'generic/platform=iOS' -archivePath build/SimpleCapture.xcarchive -allowProvisioningUpdates
    echo "archive: build/SimpleCapture.xcarchive" ;;
  export)
    cat > build/ExportOptions.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>method</key><string>app-store-connect</string><key>destination</key><string>export</string></dict></plist>
P
    xcodebuild -exportArchive -archivePath build/SimpleCapture.xcarchive -exportPath build/ipa \
      -exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates
    echo "export-ipa: build/ipa" ;;
esac
