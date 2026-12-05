# Releasing simple-capture for iPhone and iPad

The iPhone and iPad app is released through Xcode's own tools: an agent can build and check
everything up to the archive, and the owner signs, uploads, tests through TestFlight and
submits. Nothing in this repository uploads a build or changes App Store Connect (docs/PLAN.md
trap 34).

## The shared App Store record

The app uses the bundle ID `com.simplecapture.desktop`, the same App Store record as the Mac app.
Some fields belong to the record and are shared by the Mac and iOS listings; others belong to
each platform's version.

| Shared by both listings | Separate for iOS |
|---|---|
| Name, subtitle, privacy policy URL, categories, age rating, App Privacy label, price and availability | Description, keywords, promotional text, support and marketing URLs, screenshots, What's New, review notes, builds and version numbers |

- The desktop repository keeps the shared fields in its `appstore/` folder, and its app-store
  workflow (`scripts/asc/asc.py prepare`) writes them on every Mac release. Change a shared field
  there as well as in App Store Connect, or the next Mac release puts the old value back.
  `asc.py` ignores iOS versions and builds (desktop task D8.1).
- The shared subtitle, "Screen Recorder & Editor", is true of both apps since the phone records
  the screen (ADR-058), so it stays. `python3 -I appstore/ios/check.py --release` reads the
  name and subtitle through the engine pin and fails if either breaks a listing rule.
- The privacy policy URL points to the desktop repo's `docs/PRIVACY.md`. Its "iPhone and iPad"
  section (desktop task D8.1) must be on the desktop `main` before the first iOS submission; it
  says what this repo's [PRIVACY.md](PRIVACY.md) says.
- The App Privacy label stays "Data Not Collected". The app's privacy manifest
  (`app/Resources/PrivacyInfo.xcprivacy`) declares no tracking and no collected data.

## Before a release

1. `main` has everything to release, and `just check` passes.
2. The version is in `app/project.yml`: `MARKETING_VERSION` (0.1.0 for the first release, the
   same numbering as the Mac app) and `CURRENT_PROJECT_VERSION`, the build number. The build
   number must be higher than every build already uploaded for that version on iOS; Mac builds
   do not count. Start at 1 and add 1 for every upload.
3. `CHANGELOG.md` has a `## <version>` section. From the second version on, it is the text of
   What's New (paste it as plain text, without the Markdown). The first version sends none.
4. `python3 -I appstore/ios/check.py --release` and `python3 -I appstore/ios/test_check.py`
   pass (lengths, banned and hype words, claims the phone cannot keep such as recording one app
   or a cloud, the required review-note topics, keyword format, the shared name and subtitle).
5. The privacy manifests still match the binaries: the app and both extensions (the broadcast
   upload extension and the widget extension). After `SC_ARCHIVE_UNSIGNED=1 just archive` (or a
   signed `just archive`), list the required-reason symbols each one links:

   ```bash
   A=build/SimpleCapture.xcarchive/Products/Applications/SimpleCapture.app
   for b in "$A/SimpleCapture" "$A"/PlugIns/*.appex/*; do
     file "$b" | grep -q Mach-O || continue
     echo "== ${b#$A/}"
     xcrun nm -u "$b" | grep -E '_(stat|lstat|fstat|fstatat|getattrlist|getattrlistbulk|fgetattrlist|statfs|statvfs|fstatfs|fstatvfs|mach_absolute_time)$|NSUserDefaults|VolumeAvailableCapacity|VolumeTotalCapacity|systemUptime|activeInputModes|NSFile(Modification|Creation)Date|NSFileSystemFree|NSURL(Content)?(Modification|Creation|Access)Date|(creation|contentModification|contentAccess)Date'
     strings "$b" | grep -xE 'systemUptime|activeInputModes|attributesOfItemAtPath:error:|attributesOfFileSystemForPath:error:'
   done
   ```

   Every category in a binary's output must have an entry in that bundle's privacy manifest
   (see ADR-046 and ADR-075 for which reason fits which use). Today only the app links any; the
   extensions link none and so carry no manifest. If an extension starts to, add
   `Broadcast/PrivacyInfo.xcprivacy` or `Widgets/PrivacyInfo.xcprivacy` (XcodeGen copies it as
   a resource of that target).
6. Every Info.plist usage string in `app/project.yml` still says what the feature does
   (camera, microphone, photo library add, local network, speech recognition).

## Build the archive and the IPA

```bash
just archive       # release Rust library for the device, then a Release archive for generic iOS
just export-ipa    # build/ExportOptions.plist (app-store-connect), then build/ipa/SimpleCapture.ipa
```

- `just archive` writes `build/SimpleCapture.xcarchive` and prints its version and build. It
  signs automatically with team K9LZ5QLRFQ and passes `-allowProvisioningUpdates`, so Xcode may
  create the iOS App Store provisioning profile and, the first time, an Apple Distribution
  certificate. That is an owner step: run it signed in to Xcode with your Apple ID.
- `SC_ARCHIVE_UNSIGNED=1 just archive` archives with code signing off and without provisioning
  updates. It proves the Release build compiles and links, and is what an agent runs; its archive
  cannot be exported or uploaded.
- After an archive, `build/ScMobile.xcframework` holds only the device library; `just build`
  puts the simulator one back.
- `just export-ipa` writes `build/ExportOptions.plist` (method `app-store-connect`, destination
  `export`, automatic signing, Xcode does not change the version or build number), then exports
  the signed archive to `build/ipa/`. It never uploads.
- Export compliance: `ITSAppUsesNonExemptEncryption` is false in the Info.plist, so App Store
  Connect does not ask for each build. The app uses only encryption built into iOS, for the
  Your Devices link and nothing else: TLS 1.2 with a pre-shared key from Network.framework, the
  pairing key exchange from CryptoKit (X25519, HKDF-SHA256, AES-GCM to seal the link key,
  HMAC-SHA256 to confirm it) and the Keychain. It implements no cipher of its own and bundles no
  crypto library; the Rust engine's SHA-256 only names files. Encryption used only through the
  operating system, to authenticate the user's own devices and protect their connection, is the
  case Apple lists as exempt from export documentation (ADR-075). If a build ever adds its own
  or a bundled cipher, answer the export questions in App Store Connect instead.

## Upload (owner)

Either:

- **Xcode Organizer:** Window > Organizer > Archives, select the archive (`just archive` puts it
  in `build/`; open it with `open build/SimpleCapture.xcarchive` to add it to the Organizer),
  Distribute App > App Store Connect > Upload.
- **Command line,** with the existing App Store Connect API key
  (`~/.appstoreconnect/private_keys/AuthKey_<key id>.p8`):

  ```bash
  xcrun altool --upload-app -t ios -f build/ipa/SimpleCapture.ipa \
    --apiKey <key id> --apiIssuer <issuer id>
  ```

App Store Connect processes the build in 10 to 30 minutes and emails when it is ready, or when
it rejects it (for example ITMS-91053 for a missing privacy manifest reason).

## TestFlight (owner)

1. App Store Connect > the app > TestFlight. The iOS build appears under iOS builds.
2. Add yourself to an internal testing group and install the build with the TestFlight app on
   an iPhone and an iPad.
3. Run the TestFlight smoke test in `docs/MANUAL_TEST.md` on both. This is ★ Gate M11.

## First iOS submission (owner)

1. App Store Connect > the app > Add Platform > iOS (once). The shared name and subtitle stay as
   they are.
2. On the iOS version 0.1.0 page, paste from `appstore/ios/metadata/en-US/`:
   `description.txt`, `keywords.txt`, `promotional_text.txt`, `support_url.txt`,
   `marketing_url.txt`. Copyright: "2026 Gavin Johnson", as on the Mac version.
3. Screenshots: `just build`, then `just store-shots` (headless: it creates and boots its own
   simulators, sc-store-iphone and sc-store-ipad, and never opens Simulator.app). It writes five
   PNGs per device to `build/store-shots/iphone-6.9/` (1320 × 2868, iPhone 18 Pro Max) and
   `build/store-shots/ipad-13/` (2064 × 2752, iPad Pro 13-inch), the sizes App Store Connect
   requires; it scales them down for smaller devices. `-scStoreShots 1` hides the debug-only Lab
   button. Look at every shot before uploading (the demo project is synthetic, and a preview
   drawn late shows black; run it again or raise `SC_STORE_WAIT`), then upload them in
   file-name order. They are never committed.
4. App Review Information: sign-in not required; paste `review_notes.txt` into Notes; your
   contact details go only into App Store Connect. The notes send App Review to simple-capture
   for Mac for Remote and Record for This Mac, so a Mac version with the device link must be on
   the Mac App Store (or in review alongside) before the iOS submission.
5. Select the TestFlight-tested build, check that the age rating and App Privacy ("Data Not
   Collected") are unchanged, and submit for review.

## Later versions

Raise `MARKETING_VERSION` (and reset `CURRENT_PROJECT_VERSION` to 1, or keep raising it), add the
`CHANGELOG.md` section, update the store text if features changed, run the checks above, then
archive, export, upload, TestFlight and submit as before, with What's New from the changelog.

## What only the owner can do

- Sign in to Xcode and run the signed `just archive` and `just export-ipa` (they may create the
  Apple Distribution certificate and the App Store profiles for the app and both extensions,
  `com.simplecapture.desktop.broadcast` and `com.simplecapture.desktop.widgets`).
- Upload, TestFlight on an iPhone and an iPad (★ Gate M11), and the device checks in
  `docs/MANUAL_TEST.md` that the simulator cannot run (screen broadcast, cameras, the device link,
  Handoff, the Record control and Live Activities, captions on a device).
- Add the iOS platform in App Store Connect, paste the store text, upload the screenshots, fill
  App Review Information and submit.
- Publish the desktop repo's `docs/PRIVACY.md` "iPhone and iPad" section, which the shared
  privacy policy URL points to, before submitting.
- Ship a Mac version with the device link, so App Review can try Remote and Record for This Mac.
