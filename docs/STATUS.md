# Status

Plan: [PLAN.md](PLAN.md) (frozen). Owner instruction 2026-12-01: carry on past ★ gates without
stopping; gates stay open until the owner runs them on a device.

**Next task:** the remaining work is the owner's ★ gates, the owner decisions in "Questions for the owner" 9, and the desktop tasks listed under "Start here" (D2.1 approval, D3, D4.3, D7.2 helper, D8, D9).

**Parity and device-link review (2026-12-04, ADR-066):** four read-only reviews (feature parity,
duplicated code, the phone as a value-add, device-to-device communication) were turned into
fixes: camera-take thumbnails and waveforms and take sound kept out of the main waveform and
captions; sharing survives Control Center and banners; Handoff can copy a project open in the
phone's editor; `.scpair` asks first; arrival notice kept; per-reason screen-awake; staging
cleanup; readable link errors; Mac-matching countdown, wording, Restart/Discard and ⌘L; the
Mac's vertical "TikTok, Reels & Shorts" export with Switch Frame to 9:16; Recently Deleted for 30
days (ADR-067). CI had failed twice on a slow type check in LibraryScreen (fixed in d2364d2). Mac-side
fixes are desktop PRs (link reliability ADR-082, undo steps, shared landing ADR-084). Checks:
MANUAL_TEST "Parity and device-link fixes".

**Adversarial review of ADR-089 to ADR-092 (2026-12-23, ADR-093):** three independent reviews
(privacy and App Review, copying and New Recordings, Send Back's data safety). Fixed: a live camera
that went on after the screen recording, Record for This Mac staying on unseen, New Recordings
going on after Off or Forget and losing some recordings, and a camera take lost when its project was
replaced meanwhile; the desktop side is in ADR-096's update. Checks: MANUAL_TEST SB4, SC8, SC9,
AR6 to AR8.

## Notes on the plan vs this machine (2026-12-01)

- Part J's "no simulator runtime" and "xcode-select points at the Command Line Tools" are out of date: Xcode 27.2 is selected and the iOS 27.2 runtime is installed.
- The repo had no LICENSE (Part A.1 expected `gh repo create --license mit` to add one); M0.1 adds it with the desktop's copyright line.
- `sc-iphone` is created from the `iPhone 18 Pro` device type on the newest installed iOS runtime.

## Start here (owner, 2026-12-02)

**What is on `main`:** M0-M8 and M11 (agent-safe parts): Library, Record (two cameras + mic, pause,
recovery), the full editor (clip edits, camera bubble, frame, sound, text, blur boxes, Remove
Silences), Export to Photos/Files (MP4/MOV H.264/HEVC, GIF), Import from Photos, Add Yourself, the
debug Lab, Settings, iPad layout, keyboard shortcuts, accessibility audit, icon, privacy manifest,
store text. Copy to Mac (M9, phone side; the Mac side is desktop D6, not built yet) and Captions (M10) are on `main` too.

**Try it on a device**
- iPhone: connect, unlock, `just device` (Release build, automatic signing; the Lab is not in it).
- Debug build with the Lab (what the agent used on your iPad):
  `just rust all && just gen && xcodebuild build -project app/SimpleCapture.xcodeproj -scheme SimpleCapture -configuration Debug -destination 'id=<UDID>' -derivedDataPath build/dd-device -allowProvisioningUpdates -allowProvisioningDeviceRegistration`,
  then `xcrun devicectl device install app --device <UDID> build/dd-device/Build/Products/Debug-iphoneos/SimpleCapture.app`.
  The current debug build is already installed on your iPad.
- Hands-on checks per milestone: docs/MANUAL_TEST.md. Lab numbers measured on your iPad are in the
  table below; Two cameras still needs you (the camera prompt).

**★ gates:** all open; the agent never marks them. Suggested order: M0 (iPhone Lab + `just device`),
then M1-M8 with docs/MANUAL_TEST.md, then D6/M9 and D7/M10 once merged, then M11.

**Desktop repo:** merged with green CI: D0.1, D1.1-D1.3, D3.1 results (ADR-071: P1, P2, P4, P6
pass; P3 and P5 are yours, steps in the desktop STATUS), D4.1-D4.3 (SimpleCaptureKit, the link and
the `sc-companion link` helper with its Rust wrapper), D5.1-D5.3, D7.1, the D7.2 helper half
(`transcribe`, `locales`; the hand run with a real model is yours), the yanked-crate fix, the link's
exports and push both ways (#24, ADR-074) and D6 (#25, ADR-075: the helper bundled, and the Mac
Library's "Copy with iPhone or iPad…" and "Send to iPhone or iPad…"; D6.4's wording waits on #17;
the desktop STATUS carries "RELEASE HOLD: device link in progress" until Gate D6). The iOS engine
pin is desktop main 8343675. **D2.1 #17 waits for your approval of the SPEC wording (★ Gate
D2).** D7.3 (captions in the Mac editor) is done (desktop #29, ADR-079). Not started: D8, D9.

**Copy to and from the Mac (2026-12-03, ADR-059):** the phone serves its Exports (Export →
Mac, or Library › Exports) and receives projects (into the Library) and videos (into Exports) from
the Mac app. Try it with a signed local bundle of the Mac app (`scripts/local-bundle.sh` in the
desktop repo, never the dev host): desktop MANUAL_TEST DL0–DL15 and this repo's MANUAL_TEST "Both
ways" B1–B5.

**CI:** green. GitHub's macos-26 image has only Xcode 26.6 (Swift 6.2) and iOS 26.5; two Swift 6.2
incompatibilities were fixed so the app builds there, and CI runs `just check-ci` (every unit test
and a UI smoke set; ADR-057) because the full UI suite times out on hosted runners. The full
`just check` passes locally (25 min).

**Screen recording (2026-12-03, ADR-058):** the Record screen opens on Screen: Screen (entire
screen or a selection), Camera (the camera recorder as before) or Screen + Camera (front or back).
A broadcast upload extension records the screen, the microphone and the apps' sound; the app
turns each recording into a project. Screen + Camera records the camera live on M1-or-later
iPads (Picture in Picture), otherwise Add Yourself opens right after with the chosen camera.
Device checks: docs/MANUAL_TEST.md "Screen recording". **Owner step:** the App ID now has App
Groups, so regenerate the Mac App Store provisioning profile (`scripts/appstore-setup.sh`) and
the CI secret before the next Mac store build.

**App Store readiness (2026-12-04, ADR-075):** store text for everything the app does now
(appstore/ios, `check.py --release` passes), privacy policy (docs/PRIVACY.md, effective December 4,
2026) and the in-app summary, usage strings including speech recognition, the required-reason scan
of the app and both extensions (`SC_ARCHIVE_UNSIGNED=1 just archive` succeeds), CHANGELOG 0.1.0,
and docs/RELEASING.md "What only the owner can do". Screenshots: `just build && just store-shots`
once the UI settles.

**Questions for you** are collected under "Questions for the owner" below.

## Device measurements taken by the agent (owner's iPad, 2026-12-02)

With the owner's go-ahead the agent ran the Lab (quick mode, debug build) on the owner's iPad Pro
11-inch (iPad8,1, A12X, iPadOS 26.7.2). These are not gate passes: the M0 gate still needs the
owner on an iPhone, and Two cameras needs the camera prompt answered on the device.

| Lab item | Result |
|---|---|
| Text (M0.6) | PASS: FreeType, 0 characters without a font, colour emoji |
| Render (M0.8) | PASS: slowest second 59.4 fps, 0 frames while parked, frames after resuming |
| Audio clock (M0.9) | PASS: largest drift 1.1 ms over 10 s (limit ±20 ms) |
| Export (M0.10) | PASS: avc1 1920×1080 30 fps, BT.709, AAC 48 kHz stereo, 0 ms audio gap, 1.68× real time (0.53× before ADR-039) |
| Decode (M0.11) | PASS: 300/300 frames at 674 fps, 1080p HEVC, memory growth 0.1 MB |
| Two cameras (M0.12) | not run (needs the camera prompt answered on the device) |

Re-run on 2026-12-02 after layers 3 and 4 merged: Text, Render (59.4 fps), Audio clock (1.0 ms),
Export (1.65×) and Decode (677 fps) all still PASS.

## Tasks

- [x] M0.1 Repo skeleton: `just doctor` exits 0 (creates sc-iphone from iPhone 18 Pro on iOS 27.2; warns on the provisional pin)
- [x] M0.2 Engine submodule: engine pinned to desktop main 0c632df (D0.1-D1.3 merged as #7, #12, #9, #10); `test -f engine/crates/av-apple/Cargo.toml` and `merge-base --is-ancestor HEAD origin/main` pass. Gate D1 (the owner's Mac smoke test) is still open.
- [x] M0.3 Spike S1: Cargo wiring: `cargo tree -p sc-mobile` shows simple-capture-core from engine/crates/core; host test passes; check-lock ok (ADR-002)
- [x] M0.4 Spike S4: UniFFI, xcframework, app skeleton: `just build` succeeds; `just test-sim` runs the three FFI tests (function, object, callback from a Rust thread) and the launch UI test, all pass; `just sim-shot hello` shows `sc-mobile 0.1.0`; ADR-003
- [x] M0.5 CI: GitHub CI green on bc6ffb5 (run 47145488760, macos-26, Xcode 26.6, iOS 26.5): lint, cargo-deny, netcheck, Rust host tests, build, 478 unit tests, the UI smoke set, engine pin on desktop main (`just check-ci`, ADR-057); the full UI suite passes in the local `just check` (64 UI tests, 0 failures)
- [x] M0.6 Spike S2: Skia and text: `text_smoke` renders Latin ink and colour emoji in the simulator (Swift test) and on the host; Skia args.gn for ios-sim and ios show skia_use_freetype=true and skia_enable_fontmgr_custom_empty=true (the later assignment wins, as on the desktop); sc-mobile builds for aarch64-apple-ios and -sim
- [x] M0.7 Spike S3: time-stretch library: sc-mobile with simple-capture-player (output) builds for aarch64-apple-ios-sim and aarch64-apple-ios (signalsmith-stretch through bindgen) with the BINDGEN_EXTRA_CLANG_ARGS line
- [x] M0.8 Spike S5: wgpu on a `CAMetalLayer`: Lab Render item (demo through the compositor into a CAMetalLayer, frame rate, background/foreground resume); simulator test; device numbers in the Lab log
- [x] M0.9 Spike S7: audio clock: Lab Audio clock item (now_tl vs wall clock, quick 10 s and full 60 s); device numbers in the Lab log
- [x] M0.10 Spike S9: in-process export: Lab Export item validates codec, size, fps, duration, BT.709, AAC; passes in the simulator (speed judged on a device only, per M0.10); the in-app export is also proven by ExportEngineIntegrationTests
- [x] M0.11 Spike S6: decode on a device: Lab Decode item (synthetic HEVC through sc_av_apple::decoder(), every frame, fps, memory); passes in the simulator at reduced size
- [x] M0.12 Spike S8: two cameras: Lab Two cameras item (hardwareCost, dropped, track durations, thermal); says 'needs a device' in the simulator
- [x] M0.13 Spike S10: signing under the shared bundle ID: with the owner's go-ahead (2026-12-01, iPad Pro 11-inch, iPadOS 26.7.2) `xcodebuild -allowProvisioningUpdates -allowProvisioningDeviceRegistration` created an Apple Development identity and \"iOS Team Provisioning Profile: com.simplecapture.desktop\", registered the iPad, and the M0.6 build installed and launched (devicectl: process running). Still to do at the gate: an iPhone
- [x] M1.1 Port the session layer: session layer ported (engine.rs, editor*.rs, library.rs, exports.rs, dto.rs, stage.rs, sink.rs; docs/FFI.md, PORTED_FROM.md); host tests: open, every EditOp kind, undo/redo, autosave, reopen, set_active gate (tests/session.rs 13 pass)
- [x] M1.2 Demo project: debug_make_demo writes real .mov tracks through sc_av_apple::writers() (H.264 in the simulator, HEVC on devices and the Mac; ADR-016); host test and a simulator run of the test binary pass
- [x] M1.3 Swift engine layer: EngineClient actor, event hub, mirrors; every one of the 96 Rust fixtures decodes and the round-trip types round-trip (MirrorFixtureTests); removing a mirror field fails the test (proven, restored)
- [x] M1.4 Library screen: Library grid, rename, delete with confirmation, empty state, badges, router; UI tests and screenshots on iPhone and iPad
- [x] M1.5 Player: Editor preview through attach_layer, play/pause, scrubber, D.6 lifecycle; UI tests: plays two seconds, ten background/foreground cycles
- [x] M1.6 Library and Playback sections of MANUAL_TEST: docs/MANUAL_TEST.md Library and Editor sections
- [x] M2.1 `assemble.rs`: assemble.rs begin/finish/discard/add_tracks per G.1; sync test and recovery test pass on the host (tests/assemble*.rs 29 pass)
- [x] M2.2 `RecordingClock`: RecordingClock with table-driven Swift tests (no pause, pauses, straddling audio, before t0)
- [x] M2.3 `TrackWriter`: TrackWriter mirrors av-apple writer.rs settings (ADR-009); simulator test writes 3 s and checks codec, size, duration, fragments
- [x] M2.4 Recorder: Recorder with synthetic two-camera input and pause; RecorderTests pass (pause-edge fix, ADR-036)
- [x] M2.5 `CameraCaptureSource`: CameraCaptureSource (multi-cam, format ladder, hardwareCost, 420v, HDR off, rotation) compiles for simulator and device; behaviour is a ★ gate item
- [x] M2.6 Record screen: Record screen with explainers, modes, mic meter, pause, orientation lock, D.6 rules, Settings defaults; RecordFlowTests (4) pass
- [x] M2.7 Recovery in the UI: recovery UI test: app killed mid-take, relaunched, take is 'recovered' and shown with the badge
- [x] M2.8 `just fixture`: tests/fixture.rs make_phone_fixture (ignored) writes build/fixtures/phone-v1.sc; ran once
- [x] M3.1 Editor shell: editor shell: top bar, rename, Undo/Redo, transport, flush on close
- [x] M3.2 Timeline view: TimelineView bound to the document and editor-media (thumbnails, waveforms), pinch, pan, tap, scrub
- [x] M3.3 Clip edits: split, trim, ripple and range delete, duplicate, reorder, copy/cut/paste, speed, mute; one UI test each with Undo (13 pass)
- [x] M3.4 Editor section of MANUAL_TEST: docs/MANUAL_TEST.md Editor section
- [x] M4.1 Camera bubble: camera bubble on the preview (drag, pinch, snap, VoiceOver actions), every CameraKey option, keyframes, link/unlink and slide; engine tests and UI tests with Undo (ADR-040 to ADR-044)
- [x] M4.2 Frame panel: Frame panel: six shapes, Fit/Fill whole and per section, solid/gradient/picture backgrounds through background_image
- [x] M4.3 Sound panel: Sound panel: on/off and volume per track
- [x] M5.1 Text: Text: every desktop style control, presets, on-preview move/resize/rotate/typing, text lane; UI tests with one undo step per gesture or slider drag (ADR-045)
- [x] M5.2 Blur and black boxes: blur and black boxes: add, draw on the preview, move, resize, style, timing lane
- [x] M5.3 Remove Silences: Remove Silences: suggested level, list, timeline marks, one delete_ranges edit
- [x] M6.1 `export_run.rs`: export_run.rs: whitelist before plan(), NV12 frames, 48 kHz blocks to mix_samples, GIF RGBA, restart/cancel; tests/export_run.rs 11 pass
- [x] M6.2 Swift writers: VideoExportWriter (pull loop, 420v pool, BT.709 tags, AAC) and GifExportWriter; simulator tests validate H.264 MP4, HEVC MOV, GIF, cancel, pause/resume, restart after failure (ADR-010)
- [x] M6.3 Export sheet: export sheet with engine options, estimate, Photos/Files, progress, cancel, keep-awake, pause while inactive; UI tests and a real-engine integration test
- [x] M6.4 Last-used settings per format and named presets: last-used settings per format and named presets
- [x] M7.1 Import transcoder: import transcoder: rotation, HDR to SDR, 60 fps, H.264, audio mixed to stereo 48 kHz; tests on generated clips
- [x] M7.2 Import sheet: import sheet with free-space rule and errors
- [x] M7.3 `add_tracks`: add_tracks with preconditions, mic-2, two-mic mix proven on the host (tests/assemble_add_tracks.rs)
- [x] M7.4 Add Yourself flow: Add Yourself: confirm, clip at host time T, front camera and mic, headphone rule, add_tracks; tests with the synthetic source
- [x] M8.1 Regular-width editor layout: iPad inspector column (scrolls, tool menu), tall timeline when it fits, iPhone sheet keeps the tool's lane visible, phone landscape fits; editor UI tests size-class aware
- [x] M8.2 Hardware keyboard shortcuts and pointer hover: every desktop editor key as an app menu command (shown in the iPad ⌘ list), pointer hover effects; keyboard unit and UI tests; table in MANUAL_TEST
- [x] M8.3 Any window size: screenshots of Library, Editor, Record on iPhone 17e, 18 Pro, 18 Pro Max (portrait and landscape), iPad mini, iPad Pro 13 landscape; iPhone Duo inner screen could not be captured by simctl (manual step)
- [x] M8.4 Accessibility: AccessibilityAuditUITests run performAccessibilityAudit on every screen and editor tool on iPhone and iPad; contrast and clipping fixes; Reduce Motion respected
- [x] M8.5 Settings (defaults, Storage, About with licenses): Settings: recording defaults, Storage, About, generated licence list
- [x] M8.6 App icon, launch screen, display name: opaque 1024 icon from the desktop glyph with dark and tinted variants; launch screen; display name simple-capture
- [x] M9.1 Engine bump to the M9 pin, SimpleCaptureKit package, netcheck: engine bumped to 5c7cd1a (D4.1, D4.2 on desktop main); SimpleCaptureKit local package (SCLink, SCLinkProtocol); netcheck allows networking imports only under app/Sources/Link
- [x] M9.2 `ProjectProvider`: LibraryProjectProvider: list from the Library JSON, tracks-first file order, hash cache by (path, size, mtime), poster JPEG, states, .on-mac.json marker read by Rust library (on_mac)
- [x] M9.3 Link service and UI: LinkService: listener only in the foreground with Copy to Mac on, Keychain key, QR pairing (VisionKit) and a debug paste field, paired Macs, Forget All, keep-awake, bye{background}; Copy to Mac screen and Settings row; Info.plist local network keys
- [x] M9.4 Tests: loopback tests: an in-process LinkClient pairs with a fixed secret, lists, pulls the demo byte for byte, done marks On your Mac, bye{background} on resign-active, reconnect after active, Forget All rejects the old key; LinkUITests drives the real app. Gate D6 (a real Mac) is open: desktop D6 is not built yet
- [x] M10.1 Engine bump for captions, port the caption actions: sc-mobile captions.rs: captions_status, captions_audio (16 kHz mono WAV of one track), captions_apply (one undo step, cached transcript), captions_remove; host tests (engine at 5c7cd1a with D7.1 and D7.2-lib)
- [x] M10.2 Speech-permission check on a real run: no NSSpeechRecognitionUsageDescription added: SpeechAnalyzer on a file shows no permission step in Apple's material; to confirm on a device (manual CAP-2)
- [x] M10.3 Captions panel: Captions panel: language, Download from Apple only on tap, Generate, Regenerate when the clips changed, Remove
- [x] M10.4 Caption tests with a fake transcript: fake-transcript tests (generate, one-step undo, remove, edit keeps the caption key); TextItem round-trip fixture has a caption; CaptionsUITests 3/3 on iPhone and iPad
- [x] M11.1 PrivacyInfo.xcprivacy and export compliance: PrivacyInfo.xcprivacy from the binary's symbols (C617.1, E174.1/85F4.1, 35F9.1, CA92.1); ITSAppUsesNonExemptEncryption false; PrivacyManifestTests
- [x] M11.2 Version, README, CHANGELOG, MANUAL_TEST, RELEASING: 0.1.0 (1); README, CHANGELOG, docs/RELEASING.md, docs/PRIVACY.md; TestFlight smoke list in MANUAL_TEST
- [x] M11.3 Store text and screenshots: appstore/ios metadata and check.py (no screen-recording claim); `just store-shots` writes 6.9-inch and 13-inch PNGs
  - 2026-12-05 (ADR-086): `-scDemo store` makes a synthetic six-project Library (drawn app screens, an illustrated camera person, captions, a boxed title, a blur box, cuts and markers made with edit ops); `just store-shots` waits for the app's ready file before each shot. Verified by `tests/store_demo.rs` and by looking at every PNG.
- [x] M11.4 `just archive` and `just export-ipa`: `SC_ARCHIVE_UNSIGNED=1 just archive` ARCHIVE SUCCEEDED; signed archive, export-ipa and upload are the owner's
  - 2026-12-05 (owner approved running it): signed `just archive` ARCHIVE SUCCEEDED (0.1.0 (1)) and `just export-ipa` EXPORT SUCCEEDED: `build/ipa/SimpleCapture.ipa` (22 MB), signed by Xcode's cloud-managed Apple Distribution certificate with automatic "iOS Team Store" profiles for the app, the broadcast extension and the widgets (app group present in all three). Not uploaded; upload stays the owner's.
- [ ] M12 iCloud outbox (optional)
- [x] SR.42 Text to speech (engine f8f0be1, desktop ADR-135, ADR-116 here; approved by the owner on 2026-12-26, the voice
  and ONNX Runtime on 2026-12-27): the sheet, words placed at the playhead, speed, captions from the text, the voice's
  library from pinned sources, licences. Verified by `rust/sc-mobile/tests/speech.rs`, `SpeechTextTests`,
  `SpeechEngineTests` (the real voice in the simulator) and `SpeechUITests` on an iPhone and an iPad simulator, with every
  screenshot looked at. The tests found that the sheet crashed when it opened before the voices were read, that Undo took
  two presses after one Add (on the Mac as well), and that at the largest text size a new lane pushed the title under the
  clock; all three are fixed. **Not tried on a real device yet:** speed, memory and sound (MANUAL_TEST TS1 to TS10).
- [x] SR.41 The editing of TikTok, Reels and Shorts, and export shortcuts for them and YouTube (engine 8dd8091, desktop
  ADR-120 and ADR-126 to ADR-134, ADR-114 here): crop and turn, filters and colour, backwards and speed curves, green
  screen, video over the video, stickers and emoji, movement, voice and sound effects, caption looks, cover. The new tests
  found that Undo was covered by the raised Crop panel, and that "Change the Project Too" kept the old shape until the
  autosave (the desktop had it too); both fixed. The full run on 2026-12-27 found three more, fixed: with a picture on
  screen the app could not read where things were drawn (a field pictures no longer have was still required), so
  pictures could not be dragged on the preview; a late answer to an edit put the playhead back; a swipe across the crop
  picture in the pictures panel changed the crop instead of scrolling. The sample message has a picture in it now, and the
  editor's UI tests fail when the app gets a message it can't read. The run on iPad found that the caption looks were
  drawn in the system's font when Captions was the first panel opened; the editor loads the fonts as it opens now.
  Verified on 2026-12-27: Rust 115 tests; 803 unit tests; the whole UI suite on iPhone (126 passed, 6 skipped) and
  iPad (128 passed, 4 skipped), none failed; lint, deny, netcheck and check-engine clean. Not verified: finding a
  person, which the simulator can't do, and playback on a real device: MANUAL_TEST EE1 to EE9
- [x] SR.40 Recording with the camera in clips (ADR-113): zoom, focus, exposure, light, steadying, clips with "delete the
  last clip", a length limit, slow and fast, the outline of the last frame. The new tests found that nothing could be
  recorded at the largest text size on an iPhone, because the source and camera choices pushed Record off the screen
  (older than this change; they are menus there now), and that the new rows left no room sideways (the take buttons are
  at the side now); that a take started sideways ended the app in the simulator (ADR-115); that the clock spilled out of
  its pill at the largest text, and on a sideways iPad the pill was squeezed under its own text; and that the script
  button hung below the bar on an iPad, which has room for it. Verified: with SR.41, and
  `RecordCameraUITests` on the small iPhone. Not verified: every camera control on a real iPhone: MANUAL_TEST RC1 to
  RC9
- [x] SR.39 Two editor bugs. Text added with the playhead at the end is 0.1 s long, which left "In Duration" with an
  empty range, and SwiftUI traps on one: playing to the end and tapping Add Text ended the app, since 2026-12-02. A
  slider with nothing to choose now shows its one value and is disabled. And a key pressed while the app was busy
  could act twice, because UIKit repeats a menu shortcut 0.4 s after key-down unless it has seen the key-up
  (ADR-112). Verified: `testTextAddedJustBeforeTheEnd` loses the app without the fix and passes with it;
  120 presses with the app stalled on iPad doubled one key without the fix, and with it none doubled and one repeat
  was blocked; `testASlowAppDoesNotRepeatAnEditKey` fails when the app doesn't see key presses
- [x] SR.38 Pictures, music, transitions and fades, joining recordings, and separate files (engine 634d668, desktop
  ADR-120 to ADR-125, ADR-111 here). Verified: Rust 112 tests; 757 unit tests; the whole UI suite on iPhone (118 tests, 6
  skipped, none failed); on iPad the editor, additions and export classes on 2026-12-26, and the whole suite with
  SR.41. By hand: MANUAL_TEST AX1 to AX7, K8 and K9
- [x] SR.37 A flick on an editor slider is one undo step. After a flick a slider glides on, and iOS 26 reports each
  value on the way as a drag of its own, so one flick made 8 to 15 undo steps. A step now ends after half a second
  without a change (`SliderSteps`), and a VoiceOver adjustment is a step too. Add Yourself's frame slider composes one
  picture after a flick, not one for each value, and deletes the pictures it no longer wants. Found through a failure
  of `testFramePanelEveryControlAndUndo` on iPad, whose drag had become a flick when the simulator stalled. Verified:
  `testAFlickOnASliderIsOneUndoStep` fails without the fix and passes with it on iPhone and iPad, `SliderStepsTests`,
  and the runs of SR.36
- [x] SR.36 The preview that never drew (SR.26) and pictures that held up the preview (engine 9aacc43, desktop
  ADR-119): when the first picture failed, the engine kept asking the reader that had failed, so nothing was drawn
  until the project was opened again. It opens the file again now; the engine's
  `a_first_picture_that_fails_can_be_asked_for_again` fails on the engine of that run (4b2627d). Why the simulator's
  decoder failed isn't known; it happened twice, with the Mac under load. Posters and saved frames let go of the GPU
  before they are encoded, as `compose_still` did. Verified with SR.37: `just check` exit 0 on iPhone (Rust 110 passed, 1
  ignored; 730 unit tests; UI 100 passed, 6 skipped) and every UI test on an iPad simulator (102 passed, 4 skipped).
  Not verified: real devices
- [x] SR.35 The engine of desktop ADR-119 (ADR-110, engine d25cc84): a camera take or voice-over is saved with its
  files or stays where it was recorded, the phone's own hash cache, file scan and copy ranking are gone, a received
  project isn't hashed a second time, and a copy lists the Library once instead of once per file. No link message
  changed. Verified: `just lint`, `just netcheck`, `check-lock.sh` (253 shared crates), `just build`; Rust 110 passed,
  1 ignored; 729 app unit tests passed; every UI test on iPhone: 99 passed, 6 skipped, none failed. Not verified: the
  iPad simulator, and two real devices
- [x] SR.34 A review of the whole app (ADR-109): screen recordings survive a failed write or import, each with its own
  camera; nothing opens over a recording, a take or an export; a take after a failed Stop can be stopped; errors in
  Recently Deleted stay; the zoom's Size slider and a pinch are two undo steps. Verified with SR.35, and most
  fixes were undone once to see their tests fail. Not verified: locking a real phone while a recording is saved
  (MANUAL_TEST, Screen recording 13 and 14), and a full disk during a screen recording.
  SR.26's preview that never drew came back once, in `testPlaysTwoSecondsAndThePlayheadAdvances`; SR.36 has the cause
- [x] SR.33 A drag on the timeline takes hold of what the finger went down on. iOS tells of a drag 10 to 17 points
  later, and the app looked there, so pulling a clip's edge inwards often scrolled instead of trimming, on iPhone and
  iPad. Found by running every UI test on an iPad simulator: 92 passed, 4 skipped, 6 failed; the
  others were one passing by itself again (`testExportSheetAudit`) and four tests that only suited a phone's sheet.
  Verified: seven of seven drags trim (one or two before); the six pass on iPad and iPhone;
  `testTrimStartsWhereTheFingerWentDown`; on iPhone `just lint`, 706 unit tests and the editor's UI suites (49
  passed, 5 skipped). Not run again after the fix: the UI suites outside the editor, the link, the Lab and the audits
- [x] SR.32 The review of SR.31 (ADR-108, engine 4b2627d): Handoff never opens over a recording or another
  screen, its offer lasts until the copy is here, typed marker names are kept, the text search survives the
  background and restarts at once, Save Frame waits for the tool sheet, the script is saved when the app is left,
  Earlier Versions follows
  the edits on an iPad, the Photos text names pictures, code nothing used is gone, crates as in the engine. Verified: `just check` exit 0:
  Rust 111 passed, app unit tests 706 passed, UI tests 96 passed, none failed, 6 skipped (four screenshot makers, two
  for iPad only); `PolishUITests` 9 of 9 on an iPad simulator. Not verified: two real devices, and the text search
  coming back from the background on a real iPhone
- [x] SR.31 The phone's side of desktop ADR-110 to ADR-116 (ADR-104 to ADR-107, engine 6c404af): markers and
  chapters, Save Frame, exporting a
  part, Screen Above Camera, Find Text to Hide, earlier versions, Duplicate, and which copy is newer in Your Devices, iCloud and
  Handoff. Verified: `just check` exit 0: Rust 111 passed, app unit tests 705 passed, UI tests
  95 passed, none failed, 5 skipped as before (four screenshot makers, one for iPad only).
  By hand: PO1 to PO7. Not verified: Handoff between two real devices, and text recognition on a real iPhone
- [x] SR.30 CI on 5eb9798 failed in `theSheetExportsThroughTheEngineAndPausesWhileInactive`: the estimate the sheet
  schedules overtook the one the test asked for, so the test looked while neither was in. It now waits until
  Export can start. `just check` on 2026-12-24 then failed in two of 92 UI tests: a run of
  `testTheScriptScrollsWhileRecording` left the script showing for the next one. Both now start with it hidden.
  Verified: `just test-unit` 689 passed, and the two UI tests on their own
- [ ] ★ SR.29 The trial of iOS 27 screen recording on a real iPhone (owner, MANUAL_TEST SK1). Moving screen recording over waits for it
- [x] SR.29a The trial itself (ADR-103). Verified: `screenCaptureCriteria`; an unsigned debug build for a device succeeds and links ScreenCaptureKit weakly. Not verified: that it records, which needs an iPhone
- [x] SR.28 A script beside the camera (ADR-102). Verified: `ScriptTests`, `testTheScriptScrollsWhileRecording` (iPhone simulator; its pictures looked at). By hand: TP1 to TP3
- [x] SR.27 Hold a frame, voice-over, even loudness and less noise (ADR-101, desktop ADR-105 to ADR-107). Engine pin 0bf7cd7. Verified: `just test-unit` 685 passed, `cargo test -p sc-mobile`, `testHoldAFrameAndRecordAVoiceOver` (iPhone simulator, synthetic microphone; its pictures looked at). Not verified: a real microphone, and how the sound treatment sounds on the phone. By hand: HV1 to HV5
- [x] SR.26 Stopping a copy ends it within a second when the other device has stopped reading; engine pin 23be14f. Found through a CI failure of `anotherDeviceGetsWhatTheFirstWasStillBeingSent`, whose copy could end before the test stopped it on a slow machine: with the main thread stalled for 8 s the old test fails the same way, and with `HeldRelay`, which holds the copy partway, it passes. Verified: `AutoSendTests` three times over. `just check` on 2026-12-24 ended with one failure in 90 UI tests: in `EditorM5Tests.testZoomInPanAndUndo` the simulator never drew the first preview frame (300 s). All 9 `EditorM5Tests` passed right after on their own, and `check-engine.sh` is ok. Cause not found: the app's log shows the project opened and its sound decoded, then no picture work; look here first if it happens again
- [x] SR.25 "Made with a newer version" for projects that use something this version lacks (ADR-100, desktop ADR-103), Share after saving to Photos (ADR-099), captions clear of the social apps' buttons in 9:16 (desktop ADR-104), 60 fps in the vertical preset; engine pin d6b3a32, which moves to wgpu 31. Verified: `just check` exit 0 on 2026-12-24 (90 UI tests, 5 of them skipped as screenshot or iPad-only), with `testNewerProjectNoticeAudit`, `testExportRowTitlesGrowWithTheText`, `ExportSheetModelTests` and `session.rs`; notice looked at in the simulator at the normal and largest text sizes. Not verified: wgpu 31 on a real iPhone or iPad. By hand: MANUAL_TEST export 16 to 18 and CAP-7b
- [x] SR.24 Copies through the person's own iCloud, both ways (ADR-098, desktop ADR-101), engine pin cefbfb0; hidden until the app is signed for the container. Verified against a stand-in folder, never against real iCloud: `rust/sc-mobile/tests/cloud.rs` (2), `CloudCopiesTests` (6), `CloudUITests` (3), `testCloudAudit`, `testCloudRowsGrowWithTheText`. Also: the kept-take bar and the take recorder fit the largest text (`testCameraTakesFitAtTheLargestText`), and so does the Recently Deleted row. `just test-unit` 678 passed. By hand: IC1 to IC5
- [ ] ★ Turning iCloud on (owner, after desktop v0.1.1 ships): the desktop repo's `docs/RELEASING.md`, "Turning on iCloud", then here the iCloud Documents entitlement for `iCloud.com.simplecapture.desktop` and the Info.plist key `SCCloudContainer` in `app/project.yml`, and a CHANGELOG line
- [x] SR.23 New recordings can be captioned by themselves (ADR-097, desktop ADR-098). Verified: `AutoCaptionsTests` (6) in `just test-unit` (665 passed), `rust/sc-mobile/tests/captions.rs`. A real speech model needs a device: CAP-10 to CAP-12
- [x] SR.22 Arrows, boxes and highlights (ADR-096, desktop ADR-100). Verified: `DrawEditsTests`, `EditorM5Tests.testDrawAnArrowRecolorMoveAndUndo`. By hand: DR1 to DR6
- [x] SR.21 Zooms and the picture set into its background (ADR-095, desktop ADR-099), engine pin 82de386; also the desktop's autosave fix (a title or take given while a save was running could be put back). Verified: `ZoomEditsTests`, `EditorM5Tests.testZoomInPanAndUndo`, `session.rs` `a_title_given_during_a_save_is_kept` (fails without the fix). By hand: ZF1 to ZF7
- [x] SR.20 A recording of the camera is kept until it is added or deleted (ADR-094, desktop ADR-097). Verified: `AddYourselfTests` in `just test-unit` (655 passed). By hand: KT1 to KT3.
- [x] SR.19 App Review fixes (ADR-092): one-button explainers, Record the Screen Instead after a refused camera, no microphone needed for Add Yourself, camera takes or a camera-only Record for This Mac, support address in Settings, privacy policy and review notes. Verified: `just check` exit 0 on 2026-12-23 (635 unit tests; 79 UI tests, 5 of them skipped as screenshot or iPad-only); explainer and refusal cards looked at in the simulator. By hand: MANUAL_TEST AR1 to AR5
- [x] SR.18 Copies go on after the phone locks (ADR-090) and New Recordings go to one device by themselves (ADR-091). Verified: `ContinuedCopyTests` (3), `newRecordingsGoToTheChosenDevice`, `newRecordingsAreAnnouncedOnce`. The lock itself needs a device: MANUAL_TEST SC1 to SC7
- [x] SR.17 Send Back (ADR-089, desktop ADR-096): engine pin f5d6814, `library_land_back`, `library_based_on`. Verified: engine test and the two-device loopback test, with a peer that lacks the feature. By hand: MANUAL_TEST SB1 to SB3
- [x] SR.16 Engine on desktop release/0.2 and every compatible library updated (ADR-088), refusal messages without "Allow" (ADR-087): engine pin 4126442 (0.2.0 rebased on v0.1.1), Rust 1.100.1, cargo-deny 0.22.3, serde_json 1.0.157 (RUSTSEC-2026-0649, -0650, -0659). `just lint`, `just deny`, `just netcheck` and `just build` exit 0, `just test-rust` all pass, `scripts/xcbuild.sh test` TEST SUCCEEDED: 629 unit tests, 79 UI tests with 5 skipped
- [x] SR.15 Pair keys, served progress and cached push hashes (ADR-085, desktop ADR-091 #47, #52, #54): engine pin fc12414; pair keys on both sides when both have them, `key_id` in `peers.json`, Forget revokes pair-key devices and retires the link key with the last old-way device, served-transfer rows, banner and Live Activity, `PushHashes` from `LinkHashCache` with one retry without them, names follow `hello`; silences defaults from `sc_core::silence`. `just lint` exit 0, `just test-rust` all pass, 627 unit tests, `LinkUITests` 2/2 and `SendToDeviceUITests` 1/1 pass; device checks PK1-PK8
- [x] SR.14 One copy of the shared engine code (desktop ADR-090 #48, a685c14; also ADR-091 #47): engine pin a685c14; sc-mobile calls `sc_core::captions`, `sc_decode::speech::write_wav`, `sc_core::library`, `sc_export::{store, poster, dto, target_kbps}`, `sc_record::recovery::report_json` and `sc_geometry::even_fit`; `dto.rs` and `stage.rs` deleted, `captions.rs`, `library.rs`, `exports.rs` and `export_run.rs` slimmed (docs/PORTED_FROM.md). `just test-rust` all pass with no JSON fixture changed, `just lint` exit 0, 620 unit tests (MirrorFixtureTests included), and `CaptionsUITests`, `EditorTests` (with the keyboard tests), `EditorM4UITests`, `EditorM5Tests`, `ExportSheetUITests`, `ExportsUITests`, `LibraryUITests` (48 tests, 2 skipped as before, 0 failures) pass. ADR-091's served progress and `PushHashes` were done in SR.15
- [x] SR.13 Add Yourself places the camera bubble on the first frame before recording (ADR-084, owner request): engine `compose_still`, `add_tracks` `placement`, the composing step with the live camera, the clip framed with the bubble while recording; `just test-rust` (`the_bubble_starts_where_it_was_placed`, `compose_still_renders_the_first_frame_and_the_screen_rect`), 599 unit tests (`AddYourselfPlacementTests`, `AddYourselfTests`) and `AddYourselfUITests` 4/4 plus `testAddYourselfConfirmAudit` pass; MANUAL_TEST Add Yourself 11-11c are device checks
- [x] SR.12 Open-items batch (2026-12-04, ADR-074 and ADR-078 to ADR-083): Library Select mode with Share, Send to Device and Delete for several projects; Copy for kept exports; USB cameras on iPad for camera takes and Add Yourself; Forward Delete in the editor; the copy Live Activity goes stale when suspended; a Name for this device in Your Devices; unused EditorPanelPlaceholder and TimelineDemoView removed; GeoMath/TimelineMath kept (ADR-083). 600 unit tests pass; `LibraryUITests`, `ExportSheetUITests.testCopyAKeptExportFromTheResultAndFromExports`, `ExportsUITests`, `AddYourselfUITests`, `EditorM4UITests.testRecordingCameraTakesInTheEditor`, `LinkUITests`, `SendToDeviceUITests`, `SettingsUITests`, `LaunchTests` and the Library, Add Yourself, Settings and Export audits pass; device checks LS1-LS5, CE1-CE2, UC1-UC3, YD9, CH7 and the Forward Delete row of the keyboard table. Not done: the WebM/WebP/ProRes label branches in `ExportChoices` stay (the mirrored `ExportFormat`/`VideoCodec` enums still have those cases, so the switches need them).
- [x] SR.11 Add Yourself never runs over an open editor (ADR-077; the owner's iPad showed the editor without the camera for 15-30 s after Screen + Camera): a camera arrival opens Add Yourself over the Library, finish opens the editor fresh, cancel opens it on the recording; `AppRouterTests` (592 unit tests pass), `AddYourselfUITests` 3/3 (the editor opens with `cam=1`; cancel opens it with `cam=0`)
- [x] SR.10 Screen recordings turned by ReplayKit's key as the device's turn (ADR-076, owner's iPad stored a portrait recording upside down): `.left` turns clockwise, `.right` counter-clockwise; the first key, buffer size and later changes kept in `recording.ios`; `just test-rust`, `BroadcastGeometryTests`/`BroadcastImportTests` (587 unit tests pass); MANUAL_TEST screen recording step 4 (all four orientations) is a device check
- [x] SR.9 Record for This Mac, the phone as a synced microphone or camera for a Mac recording (ADR-070, ADR-071, desktop ADR-086; I3 to I5): engine pin 53c165e, `capture_v1.json` matches the engine's byte for byte; `MacCaptureSessionTests` (11), `CaptureProjectProviderTests` (2), `LinkServiceLoopbackTests` capture pull and background hold, `CaptureForMacUITests`, `testCaptureForMacAudit` pass; device checks RC1-RC11 (needs desktop D8 and D9)
- [x] SR.8 Camera takes in the editor (ADR-065, desktop ADR-080 #31): `camera_takes_are_added_in_the_editor`, mirror fixtures, `EditorM4UITests.testRecordingCameraTakesInTheEditor` pass; device checks CT1-CT7
- [x] SR.7 Record control, Live Activities, Handoff (ADR-064): widget extension (control + Live Activity), `simplecapture://record`, Handoff advertise/continue; `ControlRequestsTests`, `HandoffTests` pass; device checks CH1-CH6
- [x] SR.6 Review fixes (ADR-063): never interrupt, transfers survive and cancel, AirDropped pairing codes and Paste, Send sheet with AirDrop, search and sort, Quick Actions, haptics and announcements, Quick Look Exports; 506 unit tests and the affected UI suites pass
- [x] SR.5 AirDrop and the share sheet (ADR-062): `.sc` package type, Share…/Send to Device…, opening AirDropped projects and videos, arrival notice; QR pairing removed (typed codes only); `IncomingDocumentsTests`, `SendToDeviceUITests` and the link UI tests pass
- [x] SR.4 Your Devices: every paired iPhone, iPad and Mac copies with every other (ADR-061, desktop ADR-076 #26): `DeviceLinksTests` (pairing both ways with a typed code, fetch and send both directions, wrong code), `LinkUITests`, `SettingsUITests`, audits pass
- [x] SR.3 Screen recording feedback (ADR-060): Home Screen drawing and dimmed outside the selection in the app; Stop from the app tried and withdrawn at the owner's request; `ScreenRecordUITests` pass
- [x] SR.2 Copy to and from the Mac, projects and exports (ADR-059, desktop ADR-074 #24 and D6 #25): engine pin de561db; `LinkServiceLoopbackTests.aMacSendsAndFetchesProjectsAndExports` (export listed and pulled; export pushed twice, second `already`; own project `already`; edited copy lands with a fresh id), `a_project_from_the_mac_lands_once`, `ExportsFolderTests`, `ExportsUITests`, `LinkUITests` pass
- [x] SR.1 Screen recording (owner request 2026-12-03, ADR-058): `just test-rust` (screen case, mirror), `BroadcastImportTests`/`BroadcastGeometryTests`/`ScreenRecordingChoicesTests` (20 unit tests pass), `ScreenRecordUITests` (2 UI tests incl. audit pass); broadcast on a device is a gate item

## ★ Gates

| Gate | What the owner checks | Result |
|---|---|---|
| M0 | Lab on iPhone: Render, Audio clock, Decode, Two cameras, Export; `just device` signs `com.simplecapture.desktop` (M0.13) | open |
| M1 | Demo project plays with sound; rotate; leave and return; rename and delete | open |
| M2 | Recording with two cameras, pauses, interruptions, recovery, Mac round trip | open |
| M3 | Timeline and clip edits | open |
| M4 | Camera, frame, sound | open |
| M5 | Whole editor checklist in MANUAL_TEST | open |
| M6 | Exports to Photos and Files, speed | open |
| M7 | Imports and Add Yourself | open |
| M8 | iPad layout, keyboard, any window size | open |
| M9 / D6 | Copy to Mac | open |
| M10 / D7 | Captions | open |
| M11 | TestFlight and submission | open |
| M12 / D9 | iCloud outbox (optional) | open |
| Feature 2 | Record for This Mac on a device with the Mac (MANUAL_TEST RC1-RC11, after desktop D9) | open |

## Questions for the owner

1. **D2.1 SPEC wording** (desktop PR #17): approve or edit the new privacy wording ("the app never
   connects to the internet …") before it merges.
2. **Shared App Store subtitle** (trap 33): "Screen Recorder & Editor" is shared with the iPhone
   listing. Since ADR-058 the iPhone app records the screen, so it is now true there too; the
   store text in appstore/ios can claim screen recording once you have checked it on a device.
   **Addressed 2026-12-04 (ADR-075):** the subtitle stays; the iOS store text describes screen
   recording and `check.py --release` passes with it. Checking the broadcast on a device is still
   yours (MANUAL_TEST "Screen recording").
3. **D5.3 Windows decode** (desktop PR #20): CI's Windows runner has no FFmpeg, so the phone fixture
   decode test skips there. Add FFmpeg to that runner (a CI dependency) or accept Linux + macOS?
4. **Desktop CI flakiness:** `crates/record/tests/session_synthetic.rs` timing tests
   (`a_resized_source_gets_a_new_section_once_it_settles`, `records_every_track_and_finalizes`,
   `retry_failing_restores_the_old_source`) fail intermittently on loaded GitHub runners; they
   passed on rerun every time here. Worth widening by design or moving to the live suite?
5. **Settings button on iOS 26:** on iOS 27 the Library's Settings toolbar button takes touches
   over its 44 pt glass; GitHub's iOS 26.5 simulator did not take a tap 3 pt above its 36 pt
   frame. On your iPad (iPadOS 26.7), check the Settings button is easy to hit; if not, it needs a
   larger custom button. **Addressed 2026-12-04 (ADR-075):** Settings is now its own 44 × 44 pt
   glass button; the UI test asserts the frame and taps near each edge, and CI's iOS 26.5 runs
   it again. The hands-on check on your iPad stays open.
6. **Captions permission (M10.2):** SpeechAnalyzer on a file appears to need no permission, so no
   usage string was added; if Generate prompts or fails on your device, add
   NSSpeechRecognitionUsageDescription (manual test CAP-2). **Addressed 2026-12-04 (ADR-075):**
   the string is now in the Info.plist ahead of time, so a prompt can never crash Captions;
   CAP-2 on your device stays open.

7. **Deeper system integration — answered 2026-12-03:** control, Dynamic Island and Handoff built
   (ADR-064); no Shortcuts/Siri, no Photos share entry. Original question: App Intents
   and Shortcuts/Siri ("Open Record", "Send latest to Mac"), a Control Center control and Lock
   Screen/Action button entry for Record, a Live Activity (Dynamic Island) while recording or
   copying, a Share extension ("Edit in simple-capture" from Photos), and Handoff "Continue on
   Mac". Widgets/Live Activities/Control need a widget extension target and a new bundle ID; the
   Share extension needs an App Group on a new App ID; Handoff uses Apple's transport.
8. **Mac keeps sharing while the app is open:** the Mac accepts copies only while its Your Devices
   sheet is open with the switch on (ADR-076, trap 29), so "Send to Device" from the phone finds
   the Mac only then. Desktop #28 (ADR-078) added a remembered "Keep sharing while simple-capture
   is open" checkbox, off by default. Should it be on by default (the Local Network prompt would
   then appear the first time the Mac app opens)? **Answered 2026-12-03: on by default (desktop
   #30, ADR-081).**
9. **The phone as a value-add to the Mac (2026-12-04 review):** each needs a yes before building (**(c), (e) and (f) answered yes and built 2026-12-23, ADR-089 to ADR-091**):
   (a) the phone as a remote for the Mac recorder (Record/Stop/Pause/switch source/markers; a new
   optional `markers` field in the project format); (b) the phone as a synced wireless microphone
   or second camera angle for a Mac recording, merged as a mic track or camera take (needs the
   link kept alive in the background during a session); (c) "send back" replacing the original
   on the device it came from, keeping a backup, instead of making "Project 2"; (d) Handoff that
   knows which copy is newer (a `rev` key in the Handoff data, a contract change); (e) copies
   that continue after the phone locks (iOS 26 `BGContinuedProcessingTask`); (f) optionally send
   new recordings to the Mac automatically; (g) Mac Continuity Camera polish (switch when the
   iPhone is mounted, warn when Reactions are on, record Desk View alongside the face camera).
10. **A renamed phone keeps its old name on the Mac (ADR-081):** the phone now sends the name typed
   in Your Devices › Name in the existing `device_name` fields, but the Mac stores a peer's name
   only when pairing (`LinkCompanion` → `PeerStore.save`) and lists that, so a device paired
   before a rename shows the old name until it pairs again. A desktop change could update the
   stored `device_name` from `hello_ok` on each connection (no protocol change; older phones
   send the same field). The phone's own peer list behaves the same and would follow with the
   per-pair-key change. Worth doing?
11. **"Not Now" before the camera and microphone prompts (ADR-087):** should the explainer cards
   lose their second buttons? **Answered 2026-12-23: yes, and fix anything else App Review might
   reject (ADR-092).**

## Blocked

(none)
