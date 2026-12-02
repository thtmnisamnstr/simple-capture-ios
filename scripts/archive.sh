#!/bin/bash
# just archive | just export-ipa (docs/PLAN.md M11.4, docs/RELEASING.md). Never uploads.
# SC_ARCHIVE_UNSIGNED=1 archives with CODE_SIGNING_ALLOWED=NO and without
# -allowProvisioningUpdates, so it never creates certificates or profiles (what an agent runs);
# such an archive cannot be exported.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ARCHIVE=build/SimpleCapture.xcarchive
APP="$ARCHIVE/Products/Applications/SimpleCapture.app"
TEAM=K9LZ5QLRFQ
case "${1:-archive}" in
  archive)
    PROFILE=release scripts/build-rust.sh device
    scripts/gen-xcode.sh
    rm -rf "$ARCHIVE"
    SIGN=(-allowProvisioningUpdates)
    [ "${SC_ARCHIVE_UNSIGNED:-0}" = 1 ] && SIGN=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
    if ! xcodebuild archive -project app/SimpleCapture.xcodeproj -scheme SimpleCapture -configuration Release \
      -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath build/dd-archive \
      "${SIGN[@]}" >build/archive.log 2>&1; then
      grep -E 'error:|requires a provisioning|No signing certificate|No Account' build/archive.log | head -30
      echo "archive: failed (full log: build/archive.log)" >&2
      exit 1
    fi
    grep -E '\*\* ARCHIVE SUCCEEDED \*\*' build/archive.log
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' "$APP/Info.plist" |
      paste -sd' ' - | sed 's/^/archive: version /'
    echo "archive: $ARCHIVE"
    echo "archive: build/ScMobile.xcframework now holds only the device library; just build restores the simulator one" ;;
  export)
    mkdir -p build
    cat > build/ExportOptions.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>export</string>
	<key>teamID</key>
	<string>$TEAM</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
P
    plutil -lint build/ExportOptions.plist
    [ -d "$APP" ] || { echo "export-ipa: $ARCHIVE missing; run just archive" >&2; exit 1; }
    codesign -v "$APP" >/dev/null 2>&1 ||
      { echo "export-ipa: $APP is not signed (SC_ARCHIVE_UNSIGNED archive?); run just archive" >&2; exit 1; }
    rm -rf build/ipa
    xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath build/ipa \
      -exportOptionsPlist build/ExportOptions.plist -allowProvisioningUpdates
    echo "export-ipa: $(ls build/ipa/*.ipa)" ;;
  *) echo "usage: archive.sh archive|export" >&2; exit 2 ;;
esac
