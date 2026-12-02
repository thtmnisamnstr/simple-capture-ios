# Status

Plan: [PLAN.md](PLAN.md) (frozen). Owner instruction 2026-12-01: carry on past ★ gates without
stopping; gates stay open until the owner runs them on a device.

**Next task:** layer 2 in progress (Library, Record, Editor, Export, Import, Lab/Settings). Engine pin still provisional (ADR-001): desktop D1 PRs #12, #9, #10 in CI.

## Notes on the plan vs this machine (2026-12-01)

- Part J's "no simulator runtime" and "xcode-select points at the Command Line Tools" are out of date: Xcode 27.2 is selected and the iOS 27.2 runtime is installed.
- The repo had no LICENSE (Part A.1 expected `gh repo create --license mit` to add one); M0.1 adds it with the desktop's copyright line.
- `sc-iphone` is created from the `iPhone 18 Pro` device type on the newest installed iOS runtime.

## Tasks

- [x] M0.1 Repo skeleton: `just doctor` exits 0 (creates sc-iphone from iPhone 18 Pro on iOS 27.2; warns on the provisional pin)
- [x] M0.2 Engine submodule: engine at c994776 (D1.3 branch tip, provisional, ADR-001); `test -f engine/crates/av-apple/Cargo.toml` passes; not yet on desktop main
- [x] M0.3 Spike S1: Cargo wiring: `cargo tree -p sc-mobile` shows simple-capture-core from engine/crates/core; host test passes; check-lock ok (ADR-002)
- [x] M0.4 Spike S4: UniFFI, xcframework, app skeleton: `just build` succeeds; `just test-sim` runs the three FFI tests (function, object, callback from a Rust thread) and the launch UI test, all pass; `just sim-shot hello` shows `sc-mobile 0.1.0`; ADR-003
- [~] M0.5 CI: workflow and rust/deny.toml written (ADR-004); `cargo deny check` passes locally; not yet green on GitHub (waits for the engine pin to reach desktop main)
- [x] M0.6 Spike S2: Skia and text: `text_smoke` renders Latin ink and colour emoji in the simulator (Swift test) and on the host; Skia args.gn for ios-sim and ios show skia_use_freetype=true and skia_enable_fontmgr_custom_empty=true (the later assignment wins, as on the desktop); sc-mobile builds for aarch64-apple-ios and -sim
- [x] M0.7 Spike S3: time-stretch library: sc-mobile with simple-capture-player (output) builds for aarch64-apple-ios-sim and aarch64-apple-ios (signalsmith-stretch through bindgen) with the BINDGEN_EXTRA_CLANG_ARGS line
- [ ] M0.8 Spike S5: wgpu on a `CAMetalLayer`
- [ ] M0.9 Spike S7: audio clock
- [ ] M0.10 Spike S9: in-process export
- [ ] M0.11 Spike S6: decode on a device
- [ ] M0.12 Spike S8: two cameras
- [x] M0.13 Spike S10: signing under the shared bundle ID: with the owner's go-ahead (2026-12-01, iPad Pro 11-inch, iPadOS 26.7.2) `xcodebuild -allowProvisioningUpdates -allowProvisioningDeviceRegistration` created an Apple Development identity and \"iOS Team Provisioning Profile: com.simplecapture.desktop\", registered the iPad, and the M0.6 build installed and launched (devicectl: process running). Still to do at the gate: an iPhone
- [x] M1.1 Port the session layer: session layer ported (engine.rs, editor*.rs, library.rs, exports.rs, dto.rs, stage.rs, sink.rs; docs/FFI.md, PORTED_FROM.md); host tests: open, every EditOp kind, undo/redo, autosave, reopen, set_active gate (tests/session.rs 13 pass)
- [x] M1.2 Demo project: debug_make_demo writes real .mov tracks through sc_av_apple::writers() (H.264 in the simulator, HEVC on devices and the Mac; ADR-016); host test and a simulator run of the test binary pass
- [ ] M1.3 Swift engine layer
- [ ] M1.4 Library screen
- [ ] M1.5 Player
- [ ] M1.6 Library and Playback sections of MANUAL_TEST
- [x] M2.1 `assemble.rs`: assemble.rs begin/finish/discard/add_tracks per G.1; sync test and recovery test pass on the host (tests/assemble*.rs 29 pass)
- [x] M2.2 `RecordingClock`: RecordingClock with table-driven Swift tests (no pause, pauses, straddling audio, before t0)
- [x] M2.3 `TrackWriter`: TrackWriter mirrors av-apple writer.rs settings (ADR-009); simulator test writes 3 s and checks codec, size, duration, fragments
- [ ] M2.4 Recorder
- [x] M2.5 `CameraCaptureSource`: CameraCaptureSource (multi-cam, format ladder, hardwareCost, 420v, HDR off, rotation) compiles for simulator and device; behaviour is a ★ gate item
- [ ] M2.6 Record screen
- [ ] M2.7 Recovery in the UI
- [x] M2.8 `just fixture`: tests/fixture.rs make_phone_fixture (ignored) writes build/fixtures/phone-v1.sc; ran once
- [ ] M3.1 Editor shell
- [ ] M3.2 Timeline view
- [ ] M3.3 Clip edits
- [ ] M3.4 Editor section of MANUAL_TEST
- [ ] M4.1 Camera bubble
- [ ] M4.2 Frame panel
- [ ] M4.3 Sound panel
- [ ] M5.1 Text
- [ ] M5.2 Blur and black boxes
- [ ] M5.3 Remove Silences
- [x] M6.1 `export_run.rs`: export_run.rs: whitelist before plan(), NV12 frames, 48 kHz blocks to mix_samples, GIF RGBA, restart/cancel; tests/export_run.rs 11 pass
- [x] M6.2 Swift writers: VideoExportWriter (pull loop, 420v pool, BT.709 tags, AAC) and GifExportWriter; simulator tests validate H.264 MP4, HEVC MOV, GIF, cancel, pause/resume, restart after failure (ADR-010)
- [ ] M6.3 Export sheet
- [ ] M6.4 Last-used settings per format and named presets
- [ ] M7.1 Import transcoder
- [ ] M7.2 Import sheet
- [x] M7.3 `add_tracks`: add_tracks with preconditions, mic-2, two-mic mix proven on the host (tests/assemble_add_tracks.rs)
- [ ] M7.4 Add Yourself flow
- [ ] M8.1 Regular-width editor layout
- [ ] M8.2 Hardware keyboard shortcuts and pointer hover
- [ ] M8.3 Any window size
- [ ] M8.4 Accessibility
- [ ] M8.5 Settings (defaults, Storage, About with licenses)
- [ ] M8.6 App icon, launch screen, display name
- [ ] M9.1 Engine bump to the M9 pin, SimpleCaptureKit package, netcheck
- [ ] M9.2 `ProjectProvider`
- [ ] M9.3 Link service and UI
- [ ] M9.4 Tests
- [ ] M10.1 Engine bump for captions, port the caption actions
- [ ] M10.2 Speech-permission check on a real run
- [ ] M10.3 Captions panel
- [ ] M10.4 Caption tests with a fake transcript
- [ ] M11.1 PrivacyInfo.xcprivacy and export compliance
- [ ] M11.2 Version, README, CHANGELOG, MANUAL_TEST, RELEASING
- [ ] M11.3 Store text and screenshots
- [ ] M11.4 `just archive` and `just export-ipa`
- [ ] M12 iCloud outbox (optional)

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

## Questions for the owner

(none yet)

## Blocked

(none)
