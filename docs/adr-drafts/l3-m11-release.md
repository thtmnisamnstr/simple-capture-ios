## ADR-XXX: The privacy manifest declares four required-reason API categories, found in the linked binary

- **Status:** Accepted (draft from stream m11, 2026-12-02).
- **Context:** M11.1 asks for `PrivacyInfo.xcprivacy` with no tracking, no collected data, and the
  required-reason entries "the binary actually uses". App Store Connect flags an upload whose
  binary references a required-reason API without a declared reason (ITMS-91053), and the
  check is done on the linked executable, so the Rust engine's symbols count as the app's own.
- **Evidence:** `nm -u` on the linked app (`SimpleCapture.debug.dylib` of the simulator debug
  build, and the Release device executable from `SC_ARCHIVE_UNSIGNED=1 just archive`) shows:
  `_stat`, `_fstat`, `_lstat`, `_fstatat` (Rust `std::fs::metadata` and directory walks in
  `rust/sc-mobile/src/library.rs`, Skia's `SkOSFile_posix`, ICU's `umapfile`), whose results
  are read only for files in the app container: project sizes for Settings > Storage, and
  `project.json`'s modification time, used only as the Library poster cache key
  (`PosterCache.swift`), never shown; `_mach_absolute_time` (`engine/crates/core/src/time.rs`,
  `engine/crates/av-apple/src/util.rs`, cpal, wgpu-hal) to measure elapsed time and stamp media
  on the host clock; `_NSURLVolumeAvailableCapacityForImportantUsageKey` (`AppPaths.freeBytes`,
  `Recorder`, `ExportSpaceCheck`) to refuse recording, import and export under 500 MB free, and
  to show "Available" in Settings > Storage; `NSUserDefaults` and `@AppStorage` (recording
  defaults, editor snapping, text styles). No active-keyboard API, no `statfs`/`statvfs`, no
  `getattrlist`, no `systemUptime`. `clock_gettime` and `sysctlbyname` also appear but are not
  on Apple's required-reason list. No file the user picks is stat'ed: imports arrive through the
  photo picker as copies in the app's temporary folder, and Files exports are copied out by the
  system document picker.
- **Decision:** Declare `NSPrivacyTracking` false, empty `NSPrivacyTrackingDomains` and
  `NSPrivacyCollectedDataTypes`, and four `NSPrivacyAccessedAPITypes`:
  - File timestamp: `C617.1` (timestamps, size or other metadata of files inside the app
    container).
  - Disk space: `E174.1` (check there is enough space before writing files) and `85F4.1` (show
    disk space to the person using the device: Settings > Storage "Available").
  - System boot time: `35F9.1` (measure time elapsed between events in the app; the value never
    leaves the device).
  - User defaults: `CA92.1` (values only this app reads and writes).
  XcodeGen picks the file up from `app/Resources` without a `project.yml` change.
  `ITSAppUsesNonExemptEncryption` stays false (already in `project.yml`; the device link uses
  only the system's TLS, which is exempt). `PrivacyManifestTests` checks the bundled file, the
  Info.plist key and the in-app policy wording.
- **Alternatives:** Declaring `DDA9.1` for file timestamps (the Library shows a date, but that
  date is `created_at` from `project.json`, not a file timestamp). Declaring `8FFB.1` for boot
  time (absolute timestamps of UIKit or AVFAudio events): the engine measures intervals, so
  `35F9.1` is the accurate reason. Declaring nothing for the Rust symbols on the theory that
  they are "SDK" code: they are statically linked into the app, so Apple attributes them to it.
- **Consequences:** A new engine dependency that calls another listed API (for example
  `statfs`) must add its category here; re-run the `nm -u` check from `docs/RELEASING.md` before
  each release. The App Store privacy label stays "Data Not Collected".

## ADR-XXX: The App Store build archives the device library only, and agents archive unsigned

- **Status:** Accepted (draft from stream m11, 2026-12-02).
- **Context:** M11.4 asks for `just archive` (Release, generic iOS) and `just export-ipa`
  (`app-store-connect`), and says uploading is the owner's. The existing script built the
  release Rust library for both the simulator and the device, and always passed
  `-allowProvisioningUpdates`, which lets Xcode create certificates, profiles and App IDs:
  something an agent must never do (C.3), and this Mac has no Apple Distribution identity.
- **Evidence:** `security find-identity -v -p codesigning` lists only Developer ID Application
  and Apple Development identities. A Release Skia build is the longest step of a release build,
  and an archive for `generic/platform=iOS` links only `aarch64-apple-ios`.
- **Decision:** `just archive` runs `PROFILE=release scripts/build-rust.sh device` (one Skia
  build, not two), `just gen`, then `xcodebuild archive` with derived data in
  `build/dd-archive`, and prints the archive's version and build. `SC_ARCHIVE_UNSIGNED=1` passes
  `CODE_SIGNING_ALLOWED=NO` and drops `-allowProvisioningUpdates`: the agent-safe proof that
  the Release build compiles and links. `just export-ipa` always writes
  `build/ExportOptions.plist` (method `app-store-connect`, destination `export`, team
  `K9LZ5QLRFQ`, automatic signing, `manageAppVersionAndBuildNumber` false so the IPA keeps
  `project.yml`'s numbers, symbols uploaded), refuses an unsigned archive, and exports with
  `-allowProvisioningUpdates` (the owner's run). Neither recipe uploads.
- **Alternatives:** Keep `build-rust.sh all` so the xcframework keeps a simulator slice after an
  archive (costs a second Release Skia build; `just build` rebuilds the simulator slice anyway).
  Destination `upload` in ExportOptions (would upload from the script; trap 34). Letting Xcode
  manage build numbers (it asks App Store Connect and rewrites the number).
- **Consequences:** After `just archive`, `build/ScMobile.xcframework` holds only the device
  library until the next `just build` (the script says so). The owner's first signed archive and
  export may create an Apple Distribution certificate and an App Store profile for
  `com.simplecapture.desktop` (iOS); those are separate from the Mac App Store ones the desktop
  CI uses.

## ADR-XXX: iOS store text lives in appstore/ios and is checked by a standard-library script

- **Status:** Accepted (draft from stream m11, 2026-12-02).
- **Context:** M11.3 asks for the iOS description, keywords, promotional text and review notes
  under `appstore/ios/`. The App Store record, its name, subtitle, privacy policy URL, category
  and age rating are shared with the Mac app, whose listing the desktop repo's
  `appstore/` and `scripts/asc/asc.py` sync on every Mac release. D8.1 says not to extend
  `asc.py` to iOS: iOS metadata is entered by hand.
- **Evidence:** `engine/appstore/check.py` and `engine/appstore/README.md` (file per field,
  limits, banned words); `engine/appstore/metadata/en-US/subtitle.txt` is "Screen Recorder &
  Editor" (trap 33).
- **Decision:** `appstore/ios/metadata/en-US/` holds only the per-version iOS fields:
  `description.txt`, `keywords.txt`, `promotional_text.txt`, `review_notes.txt`,
  `support_url.txt`, `marketing_url.txt` (this repo's GitHub page). `appstore/ios/check.py`
  (`python3 -I`, standard library) enforces the limits (4000, 100, 170, 4000), the desktop's
  banned words, other platforms, formats the phone does not export, "no network"/"offline"
  wording, any claim that the app records the screen (allowed only negated or as "the built-in
  screen recorder"), contact details, Markdown, keyword format, the required sentences (never
  connects to the internet; the Local Network prompt only from Settings > Copy to Mac; edits
  recordings from the built-in recorder), and a `CHANGELOG.md` section for `project.yml`'s
  `MARKETING_VERSION`. It warns about the shared subtitle and fails on it with `--release`.
  `appstore/ios/test_check.py` tests the rules.
- **Alternatives:** Adding `name.txt`/`subtitle.txt` here (they are shared, so a second copy
  would drift from the desktop repo, which overwrites them on every Mac release). Extending the
  desktop `asc.py` (D8.1 forbids it).
- **Consequences:** The shared subtitle must be changed in the desktop repo's
  `appstore/metadata/en-US/subtitle.txt`, not only in App Store Connect, or the next Mac release
  puts the old one back. The privacy URL is shared too and points at the desktop
  `docs/PRIVACY.md`, so that file needs its "iPhone and iPad" section (D8.1) before the first
  iOS submission.
