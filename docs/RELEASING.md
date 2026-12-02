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
- **Before the first iOS submission, change the subtitle** (trap 33). "Screen Recorder & Editor"
  is not true of the phone app, which edits screen recordings made with the built-in recorder
  but does not record the screen. Pick wording that fits both apps, at most 30 characters, for
  example "Record and Edit Videos" or "Video Recorder & Editor". Edit the desktop repo's
  `appstore/metadata/en-US/subtitle.txt` and App Store Connect; after the engine pin moves past
  that commit, `python3 -I appstore/ios/check.py --release` passes.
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
   pass (lengths, banned words, no claim that the app records the screen, the shared subtitle).
5. The privacy manifest still matches the binary. After `just archive`, list the required-reason
   symbols the app links:

   ```bash
   nm -u build/SimpleCapture.xcarchive/Products/Applications/SimpleCapture.app/SimpleCapture |
     grep -E '_(stat|lstat|fstat|fstatat|getattrlist|getattrlistbulk|fgetattrlist|statfs|statvfs|fstatfs|fstatvfs|mach_absolute_time)$|NSUserDefaults|VolumeAvailableCapacity|VolumeTotalCapacity|systemUptime|activeInputModes|NSFile(Modification|Creation)Date|NSFileSystemFree'
   ```

   Every category in the output must have an entry in `PrivacyInfo.xcprivacy` (see the privacy
   manifest ADR in `docs/DECISIONS.md` for which reason fits which use).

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
- Export compliance: `ITSAppUsesNonExemptEncryption` is false in the Info.plist (the app uses only
  the encryption built into iOS, for the Copy to Mac link), so App Store Connect does not ask for
  each build.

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

1. App Store Connect > the app > Add Platform > iOS (once). The subtitle must already be changed
   (above).
2. On the iOS version 0.1.0 page, paste from `appstore/ios/metadata/en-US/`:
   `description.txt`, `keywords.txt`, `promotional_text.txt`, `support_url.txt`,
   `marketing_url.txt`. Copyright: "2026 Gavin Johnson", as on the Mac version.
3. Screenshots: `just build`, then `just store-shots` writes PNGs for the 6.9-inch iPhone
   (1320 × 2868) and the 13-inch iPad (2064 × 2752) to `build/store-shots/`. Upload them in
   file-name order. They are never committed.
4. App Review Information: sign-in not required; paste `review_notes.txt` into Notes; your
   contact details go only into App Store Connect.
5. Select the TestFlight-tested build, check that the age rating and App Privacy ("Data Not
   Collected") are unchanged, and submit for review.

## Later versions

Raise `MARKETING_VERSION` (and reset `CURRENT_PROJECT_VERSION` to 1, or keep raising it), add the
`CHANGELOG.md` section, update the store text if features changed, run the checks above, then
archive, export, upload, TestFlight and submit as before, with What's New from the changelog.
