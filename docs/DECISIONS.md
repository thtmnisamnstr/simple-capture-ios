# Decisions

ADRs for this repo, in the desktop repo's format (`## ADR-NNN: Title`, then bold-label bullets Status,
Context, Evidence, Decision, Alternatives, Consequences). Each names the docs/PLAN.md section it
replaces or fills in.

## ADR-001: Provisional engine pin while desktop PRs are in CI

- **Status:** Accepted (2026-12-01). Fills in docs/PLAN.md M0.2 and D.3.
- **Context:** The owner asked for an unattended build without stopping at ★ gates. M0.2 pins
  the engine to "Engine pin for iOS M0", which only exists after D1 merges and Gate D1 passes.
  Desktop CI takes about 40 minutes per run.
- **Decision:** While D1's pull requests (desktop #7 to #10) are in CI, `engine/` is pinned to
  the D1.3 branch tip. `scripts/check-engine.sh` fails on a pin that is not on desktop `main`
  unless `SC_ALLOW_PROVISIONAL_PIN=1`; `just doctor` warns. As soon as D1.3 merges, the pin
  moves to the merge SHA with `just engine-bump`.
- **Consequences:** Until then `just check` needs `SC_ALLOW_PROVISIONAL_PIN=1`, and STATUS says so.
- **Update (2026-12-02):** D1 merged; the pin moved to desktop main 0c632df with `just engine-bump` (no code difference from the provisional pin).

## ADR-002: Lock-file check compares within semver ranges

- **Status:** Accepted (2026-12-01). Refines docs/PLAN.md D.3 step 3 (`scripts/check-lock.sh`).
- **Context:** UniFFI 0.33.0 needs `cargo_metadata` 0.23 and `cargo-platform` 0.3; the engine
  lock has 0.19 and 0.1 of those for its own build tools. These are semver-incompatible
  additions, not drift. Seeding with `cargo metadata` also moved `target-lexicon` from 0.13.5 to
  0.13.6, which is drift.
- **Decision:** `check-lock.sh` fails when a crate in both lock files has a version in
  `rust/Cargo.lock` that the engine lacks but the engine has a version in the same semver range
  (lock drift); it prints a note for a semver-incompatible extra version. Drift is undone with
  `cargo update -p <crate>@<new> --precise <engine version>` (done once for `target-lexicon`),
  never with a plain `cargo update`.

## ADR-003: UniFFI module map for a static-library xcframework

- **Status:** Accepted (2026-12-01). Fills in docs/PLAN.md D.3 (`just rust`).
- **Context:** `uniffi-bindgen-swift --xcframework` writes `framework module sc_mobileFFI`,
  which only works for an xcframework of frameworks. Ours holds a static library plus headers.
- **Decision:** `build-rust.sh` generates the module map without `--xcframework`
  (`module sc_mobileFFI`), with `--metadata-no-deps`, reading the metadata straight from the
  simulator `libsc_mobile.a`.

## ADR-004: UniFFI's MPL-2.0 licence and where deny.toml lives

- **Status:** Accepted (2026-12-01). Fills in docs/PLAN.md M0.5.
- **Context:** `deny.toml` is copied from the engine (targets changed to the three Apple
  targets). UniFFI and its eight sub-crates are MPL-2.0, which the engine's allow-list only
  permits per crate (as it does for Tauri's MPL dependencies, ADR-004 of the desktop repo).
- **Decision:** Allow MPL-2.0 for exactly `uniffi`, `uniffi_bindgen`, `uniffi_core`,
  `uniffi_internal_macros`, `uniffi_macros`, `uniffi_meta`, `uniffi_parse_rs`,
  `uniffi_pipeline` and `uniffi_udl`, used unmodified (file-level copyleft). The file lives at
  `rust/deny.toml` because cargo-deny runs from the Rust workspace (`just deny`).
- **Consequences:** The licences list in Settings → About (M8.5) names UniFFI under MPL-2.0.

## ADR-005: Export runner details the plan leaves open

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 "Export runner" and M6.1.
- **Context:** AVAssetWriter takes an average bitrate, not the desktop's constant-quality
  setting; `FrameRenderer` must be usable from Swift's export queue; G.2 names the
  `export-state` events but not when each is sent; the GIF delay of each frame and the audio
  codec of a soundless MP4 are not specified.
- **Evidence:** `FrameRenderer` holds Skia font objects (`RCHandle<SkFontMgr>`,
  `TypefaceFontProvider`) that are not `Send`, so it cannot sit in a `Mutex` of a
  `uniffi::Object` (compile error E0277). The desktop's VideoToolbox software path uses 0.034,
  0.056 and 0.1 bits per pixel for Small, Balanced and High (`sc_export::encode`, private), and
  `sc_export::plan` treats HEVC as needing 0.7 of H.264's bits. The desktop job sends
  `preparing`, `rendering`, then `finalizing` after the last frame, then `done`/`failed`/
  `canceled`, and progress at most every 100 ms and on the last frame.
- **Decision:** (1) The renderer lives on its own thread for the whole export; `next_video` /
  `next_gif` send it a time and wait, under the video mutex; audio has its own mutex, so Swift
  pulls video and audio from different queues in parallel. (2) `ExportInfo.bitrate` is a size
  limit's or custom bitrate as given, else width × height × fps × {0.034, 0.056, 0.1} by
  quality, × 0.7 for HEVC; 0 for GIF. (3) Events: `preparing` and `rendering` from
  `ExportRun::start`, progress (desktop shape) per frame at most every 100 ms and on the last
  frame, `finalizing` when the last frame has been pulled, then exactly one terminal state:
  `canceled` from `cancel()`, `done` (with `path`) or `failed` (with `error`) from `finish()`;
  later terminal calls are ignored. A rejected format sends no event; a failure after
  `preparing` sends `failed`. (4) GIF delays are differences of rounded cumulative
  centiseconds, so a GIF lasts exactly frames / fps (15 fps: 70, 60, 70 … ms). (5) The
  whitelist is strict: MP4/MOV need H.264 or HEVC **and** AAC (`audio: none` is refused; a
  project without sound still exports with AAC selected and `has_audio = false`); GIF needs
  `video: gif`, `audio: none`. It is checked before the project is read and before `plan()`,
  which would otherwise normalize an unsupported pair. (6) `restart()` rewinds video to frame 0
  and rebuilds the audio mix from sample 0; it does not clear a cancel.
- **Alternatives:** Creating a `FrameRenderer` per pull (re-opens decoders every frame); one
  mutex for both pulls (serializes Swift's two queues); per-frame delay `round(1000 / fps)`
  (drifts: a 15 fps GIF would run 1 % fast).
- **Consequences:** `ExportStore`'s whitelist in `exports.rs` should match `check_format`
  (exported as `sc_mobile::export_run::check_format`). Swift should map `bitrate` to
  `AVVideoAverageBitRateKey`.

## ADR-006: Track start offsets come from what the decoder reports

- **Status:** Proposed (2026-12-01). Replaces the two formulas in docs/PLAN.md G.1 `finish`
  ("video tracks: `first_sample_offset_ns = first_sample_rec_ns − (first in-file PTS)`; audio
  tracks: `first_sample_offset_ns = first_sample_rec_ns`") and refines trap 12.
- **Context:** G.3 has every Swift writer start its session at file time 0 and stamp each sample
  with its recording time, so a track whose first sample arrives late starts late inside its
  file. G.1's formulas assumed the audio reader starts its output at the first sample and that
  the first in-file PTS can be read back. M2.1 asks for a sync test that proves the formulas
  through the player.
- **Evidence:** Host test on this Mac with `sc_av_apple::writers()` / `decoder()` (the code the
  phone runs): a video track written from file time 200 ms decodes as a blank frame at file time
  0 (the empty edit before the first sample) and then the real frames at 200 ms, 233 ms, …; an
  audio track written from 300 ms reads from file time 0 with 300 ms of silence
  (`first_sample_file_ns() == 0`, a click written at 1.0 s comes out at sample 48 000). With
  G.1's formulas taken literally, `tests/assemble.rs::sync_mov` heard the click at 1.300 s
  instead of 1.000 s (the microphone late by its own start), and the camera would have been
  late by its start too, because the first frame the reader reports is the blank one at 0. The
  `.sctrk` reader, by contrast, starts audio at the first sample, where G.1's audio formula is
  right.
- **Decision:** One formula for both kinds, written in terms of what each reader reports:
  `first_sample_offset_ns = first_sample_rec_ns − first_in_file_pts + reader_origin`, where
  `first_in_file_pts = first_sample_rec_ns` by the G.3 contract (it cannot be read back through
  `Decoder`), the video reader's origin is 0 (it reports file time) and the audio reader's origin
  is `AudioReader::first_sample_file_ns()`. So video tracks get 0 and audio tracks get the
  reader's origin: 0 for AVFoundation files, the first sample's time for `.sctrk`, which is G.1's
  audio formula. The two kinds still differ (trap 12). `duration_ns` is the probed end minus the
  reader origin, so every track ends at recording time `offset + duration` = its file's end.
  `sync_mov` and `sync_sctrk` prove a click and its video frames line up through
  `TimelineAudio` and `TimelineVideo`, with the camera starting at 500 ms and the microphone at
  300 ms.
- **Alternatives:** G.1 literally (fails `sync_mov` by the start offset of each late track);
  Swift starting each writer's session at its first sample (breaks G.3's "every writer starts at
  zero" and the import path); reading the first packet's PTS (not available through the
  `Decoder` trait, and the engine is not edited).
- **Consequences:** Swift must keep G.3 exactly (file time = recording time, session at zero).
  A take recovered after a crash keeps the offsets `begin` wrote (0), which is already right for
  AVFoundation files. `first_sample_rec_ns` still matters for `.sctrk` audio and is kept in the
  JSON contract.

## ADR-007: The take's lock is held from `begin` to `finish`; editor check stays in the engine

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.1 (`begin` "takes the
  `ProjectLock`"; `add_tracks` "no editor session open").
- **Context:** `begin` and `finish` are separate FFI calls minutes apart. A `ProjectLock` that
  is dropped when `begin` returns would not protect the take while Swift writes it. The desktop
  editor does not take `ProjectLock`, so `assemble.rs` cannot see an open editor session.
- **Evidence:** `sc_core::folder::ProjectLock` writes `<pid> <token>` and treats a lock whose
  pid is dead as stale; `sc_record::recovery::recover_project` reports `Locked` for a live one.
  `tests/assemble.rs::recovery_*` leave a lock with a dead pid, as after a crash, and the scan
  recovers the take.
- **Decision:** `assemble.rs` keeps the `ProjectLock` from `begin` in a process-wide list until
  `finish` or `discard` for that folder releases it (also when `finish` fails, so a retry or
  the next launch can take it). `add_tracks` takes the lock for its own duration, so it refuses
  a take that is still recording. Checking that no editor session is open on the folder is the
  engine's job (`engine.rs`), before it calls `add_tracks`. No journal is written: recovery works
  from the `project.json` that `begin` writes.
- **Alternatives:** Dropping the lock when `begin` returns (a library rename or delete could
  run during a take); an `Arc<ProjectLock>` handed to Swift (a new FFI object outside the G.2
  surface).
- **Consequences:** `Engine.new`'s stale-lock cleanup must only remove locks whose pid is dead
  (or run before any `begin`), or it would unlock a live take.

## ADR-008: Recorder, clock edges and camera source choices the plan leaves open

- **Status:** Accepted (agent draft, capture stream; numbered by the integrator).
- **Context:** docs/PLAN.md G.3, D.6, D.7, M0.12, M2.4 and M2.5 fix the timing contract and the
  recorder's states but leave several edges open: what happens to samples after Stop, pauses that
  begin before `t0`, a take with no video, a failing optional writer, how device conditions are
  watched, how the front camera is oriented and mirrored, and when the camera pipeline is drained.
- **Evidence:** the desktop recorder (`engine/crates/record/src/session/tracks.rs`) drops samples
  before the start, fills audio gaps with silence and pads to the stop; its stop is a host time
  every track honours. `G.1` mirrors the `cam0` overlay, so the camera file must not be mirrored.
  The simulator tests in `app/Tests/Capture/` (RecordingClockTests, RecorderTests) exercise each
  rule below.
- **Decision:**
  1. **Stop is a host time.** `Recorder.stop()` stamps `stopHostNs` on the clock; samples at or
     after it are dropped and an audio buffer must end at or before it. Frames already in the
     pipeline with earlier host times are still written, so every track ends at the same instant.
  2. **Pause edges.** A pause is `[start, end)` in host time. A pause that began before `t0` counts
     only from `t0`. A pause still open at Stop is closed at the Stop. The first main frame can
     never be inside a pause. Audio buffers that touch a pause or straddle `t0` are dropped whole
     (G.3); the gap filler writes silence for the missing samples so the sound stays in sync.
  3. **Track results.** `first_sample_rec_ns` is the recording time of the first written sample
     (video: its PTS; audio: the filler's first sample). `frames` counts written video frames or
     audio sample frames including silence fill. `dropped` adds frames the writer refused
     (not ready, out of order) and frames the capture pipeline reported dropped after `t0`. A
     track with no samples is left out of `tracks` (Rust drops optional tracks).
  4. **No video.** If no main frame was written, the recorder calls `recording_discard` and fails
     with "Recording failed: no video arrived from the camera." instead of leaving an empty take
     for recovery.
  5. **Writer failures.** A failing main writer stops the take with "Recording stopped: the video
     could not be saved."; a failing optional writer is cancelled and that track is left out.
  6. **Automatic stops and warnings (D.6).** The recorder polls every second on its own queue:
     thermal `.serious` emits one warning ("Your device is getting hot. Recording stops if it gets
     hotter."); `.critical` stops with "Recording stopped: your device got too hot."; free space
     for the take folder (`volumeAvailableCapacityForImportantUsage`) under 500 MB (decimal) stops
     with "Recording stopped: less than 500 MB of storage is left."; a capture-session
     interruption or runtime error stops with "Recording stopped: the camera was needed
     elsewhere.". All of these finalize the take; `stopMessage` and an `autoStopped` event carry
     the text. The interruption reason decides the message: `.videoDeviceNotAvailableInBackground`
     is D.6's "Scene entered background", an ordinary stop with no message and no `autoStopped`
     event (`CaptureInterruption.appInBackground`); every other reason (camera or microphone in use
     by another client, multiple foreground apps, system pressure, none given) and runtime errors
     use the interruption message. The Record screen still calls `stop()` when the scene enters
     the background; whichever comes first wins and the other awaits the same result.
  6a. **Failed takes.** When the recorder itself deletes a take (begin succeeded but the source
     could not start, or no video arrived), it forgets the folder (`projectDir` becomes nil), so a
     later `discard()` from the UI only resets the recorder to `idle` and never asks Rust to delete
     a folder that is already gone. If that internal delete fails, the folder is kept and the UI's
     `discard()` retries it.
  7. **Events and threads.** `Recorder` is a `final class … @unchecked Sendable`; sink callbacks,
     writers and counters live on one serial queue, state and clock behind a lock. Events
     (`state`, `warning`, `autoStopped`) are delivered off the main thread; the UI hops to the
     main actor. A second `stop()` (or a stop during an automatic stop) awaits the same result.
  8. **Camera source.** Back camera = main track (`screen-000`), front = `camera`. Ladder: both
     1080p30 → back 1080p30 + front 720p30 → back camera alone (`one_camera`); a rung is accepted
     only when `hardwareCost ≤ 1.0` after `commitConfiguration`. Formats: 8-bit 4:2:0 only
     (`420v` preferred, `420f` accepted since the output is forced to `420v`), HDR off
     (`automaticallyAdjustsVideoHDREnabled = false`, `isVideoHDREnabled = false`), colour space
     sRGB (the BT.709 one) when offered, `automaticallyConfiguresCaptureDeviceForWideColor =
     false`. Upright frames via `videoRotationAngle` from a long-lived
     `AVCaptureDevice.RotationCoordinator` per camera (`videoRotationAngleForHorizonLevelCapture`),
     or an angle the UI sets with `setRotationAngle(_:)`. Every `prepare()` while no take is
     recording re-applies the current angle to each data connection and returns track sizes
     rotated to match; the `Recorder` calls `prepare()` at Record, so rotating the phone between
     opening the Record screen (preview) and pressing Record still gives an upright take with the
     right declared sizes. `start()` does not re-orient (the sizes were already sent to
     `recording_begin`) and the angle is frozen until `stop()`, matching the UI's orientation
     lock while recording. Preview layers own their connections and are oriented by the UI. Video mirroring is off on every connection (the `cam0` overlay
     mirrors). The microphone uses the back-facing mic port in the multi-cam session and the
     default input otherwise; its track is declared 48 kHz mono and AVAssetWriter converts if the
     hardware rate differs. Timestamps are converted from the session's `synchronizationClock` to
     the host clock.
  9. **Camera stop.** `stop()` waits 150 ms so frames captured before the Stop can arrive, then
     detaches the delegates. It leaves the session running for the preview; `endSession()` stops
     it.
- **Alternatives:** trimming audio buffers at pause edges instead of dropping them (more code, G.3
  says drop); leaving an empty take for the recovery scan (shows a broken project in the
  Library); notifications instead of polling for thermal state (more lifecycle code, same
  result within a second).
- **Consequences:** up to one audio buffer (about 20 ms) of sound at each pause edge and at the
  start is replaced by silence. Camera behaviour (ladder, rotation, HDR, interruptions) is
  unproven until the M2 ★ gate on a device.

## ADR-009: Phone track writer settings mirror the desktop writer

- **Status:** Accepted (agent draft, capture stream; numbered by the integrator).
- **Context:** docs/PLAN.md M2.3 asks the Swift `TrackWriter` to mirror every setting of
  `engine/crates/av-apple/src/writer.rs` (`Common::new`, `VideoWriter::create`,
  `AudioWriter::create`) and to list them in an ADR. G.1 fixes the project values
  (`mov_fragmented`, `hevc`/`aac`, `fragment_interval_s: 1.0`, keyframe interval 1.0 s, BT.709
  limited range). M2.3 also allows H.264 in the simulator if the simulator cannot encode HEVC.
- **Evidence:** engine pin c994776: `writer.rs` (`Common::new`, `VideoWriter::create`,
  `AudioWriter::create`, `Common::finish`); `sc_av_apple::DEFAULT_BITS_PER_PIXEL
  = 0.05` (`crates/av-apple/src/lib.rs:23`); `KEYFRAME_INTERVAL_S = 1.0` and the
  `VideoWriterSpec` built in `crates/record/src/session/control.rs`;
  `AudioWriterSpec::aac_bitrate` in `crates/platform/src/media.rs:239`;
  `RecordTuning::gap_threshold_ns = 2_000_000` (`crates/record/src/session/mod.rs:75`) and the
  gap filler in `crates/record/src/session/gapfill.rs`. Simulator test
  `TrackWriterTests.writesThreeSecondsOfVideo` (sc-capture simulator, iOS 26 runtime, Xcode
  27.2) wrote and read back `hvc1`, so the simulator's VideoToolbox encodes HEVC.
- **Decision:** `app/Sources/Capture/TrackWriter.swift` uses, per track file:

  | Setting | Value | Desktop source |
  |---|---|---|
  | Writers | one `AVAssetWriter` per track | one writer per track |
  | File type | `AVFileType.mov` (QuickTime) | `AVFileTypeQuickTimeMovie` |
  | Movie fragment interval | 1.0 s (`max(0.1)`), so the file is fragmented while writing | `setMovieFragmentInterval(frag_s.max(0.1))`, `fragment_interval_s = 1.0` |
  | `shouldOptimizeForNetworkUse` | false | false |
  | `canApply(outputSettings:)` check | yes, error if rejected | yes |
  | `expectsMediaDataInRealTime` | true | true |
  | Session start | `startSession(atSourceTime: .zero)`; samples at file time = recording time | `startSessionAtSourceTime(0)` |
  | Finish | `markAsFinished`, `endSession(atSourceTime: end)` (last video PTS + one frame, or last audio sample end), `finishWriting`; a writer with no samples is cancelled and its file removed | same |
  | Video codec | HEVC (`AVVideoCodecType.hevc`) on devices **and in the simulator** | `VideoCodec::Hevc` for every recording track |
  | Video profile | `kVTProfileLevel_HEVC_Main_AutoLevel` ("HEVC_Main_AutoLevel", 8-bit Main) | `nsstr("HEVC_Main_AutoLevel")` |
  | Width, height | the track's upright size | `spec.size` |
  | Average bit rate | `max(w × h × fps × 0.05, 100 000)` bit/s | `DEFAULT_BITS_PER_PIXEL = 0.05`, `.max(100_000.0)` |
  | Max keyframe interval | `round(fps × 1.0)` frames, at least 1 | `kfi_frames` |
  | Max keyframe interval duration | 1.0 s | `kfi_dur` |
  | Allow frame reordering | false | false |
  | Expected source frame rate | fps | `efps` |
  | Colour properties | primaries ITU-R 709-2, transfer ITU-R 709-2, matrix ITU-R 709-2 | same three keys |
  | Pixel buffer adaptor | `420v` (`kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`), width, height, IOSurface-backed | `PIX_420V`, same attributes |
  | Out-of-order video | a frame whose time is not after the previous one is dropped and counted | error + dropped |
  | Input not ready | the frame (or audio buffer) is dropped and counted; audio then shows as a gap | `Append::NotReady` |
  | Audio format | AAC (`kAudioFormatMPEG4AAC`) | `b"aac "` |
  | Audio sample rate, channels | the track spec (48 000 Hz, 1 channel); mono or stereo only | spec, `channels > 2` rejected |
  | Audio bit rate | `max(clamp(rate × 2, 16 000, 96 000) × channels, 32 000)` = 96 000 for 48 kHz mono | `aac_bitrate`, `.max(32_000)` |
  | Audio timing | sample-count layout from the first buffer (port of `GapFiller`, threshold 2 ms): late buffers get silence in front, early ones lose their overlap; PTS in a sample-rate timescale | `GapFiller`, `append_silence`, `skip_frames` |

  No H.264 fallback is used: the plan's `#if targetEnvironment(simulator)` H.264 escape hatch was
  not needed because HEVC encodes in the simulator.
- **Alternatives:** H.264 in the simulator (allowed by M2.3, rejected: it would make the simulator
  test a different codec path from the device for no reason); writing whole `CMSampleBuffer`s
  with retimed video (rejected: the pixel-buffer adaptor gives the same file time and is what the
  desktop does).
- **Consequences:**
  - The finished file is not fragmented: `finishWriting` rewrites it as `ftyp wide mdat moov`
    (observed in the simulator). Fragments exist only while writing, which is what crash recovery
    needs. The simulator test therefore checks for `moov` + `moof` boxes on disk *before*
    `finishWriting`, then checks codec, size and duration of the finished file through
    `AVURLAsset`. The desktop writer behaves the same way (same AVFoundation call).
  - M2.3 named the engine's `probe` through a debug FFI call; no such FFI exists yet, so the check
    uses AVFoundation. When `Engine` exposes a probe, the same test should also call it.
  - The simulator HEVC encoder prints "unrecognised property key" to the console; the written
    files are correct (`hvc1`, right size and duration). Check the device console at the M2 gate.

## ADR-010: Export writer details the plan leaves open (audio bitrate, default video bitrate, restart rule, threading contract)

- **Status:** Proposed (stream exportw, M0.10 / M6.2).
- **Context:** docs/PLAN.md D.7 and G.2 say Swift pulls NV12 frames and f32 audio from `ExportRun` into an AVAssetWriter, and D.6 says "an export whose writer failed while away deletes its partial file, calls `restart()` and starts again from frame 0". The plan does not say what AAC bitrate to use (the `ExportInfo` record carries only one `bitrate`), what to do when `bitrate` is 0, how "failed while away" is detected, how many restarts are allowed, or which threads call `ExportRun`.
- **Evidence:** the desktop's FFmpeg export uses AAC at 128/160/256 kbps by quality tier, 160 kbps by default (`engine/crates/export/src/encode.rs` `audio_quality`). The desktop recording writer tags BT.709 primaries, transfer function and matrix and uses `HEVC_Main_AutoLevel` / `AVVideoProfileLevelH264HighAutoLevel` (`engine/crates/av-apple/src/writer.rs`). AVAssetWriter calls a `requestMediaDataWhenReady` block only while its input is ready, so a writer that fails while no block is running is never noticed by the pull loops. In the simulator, appending a frame whose timestamp goes backwards makes AVAssetWriter fail, which the tests use to produce a real writer failure.
- **Decision:**
  - `ExportInfo.bitrate` is the video bitrate in bits per second. When it is 0 the writer uses about 0.1 bit per pixel per frame for H.264 and 0.07 for HEVC, at least 500 kbit/s.
  - AAC is 160 kbit/s (the desktop's default tier) at `info.sample_rate` and `info.channels`, until `ExportInfo` grows an audio bitrate.
  - Key frames at most every two seconds; profile High (H.264) or Main (HEVC), auto level; BT.709 tags in both the output settings and on every pixel buffer; `shouldOptimizeForNetworkUse` on.
  - The session ends at `(last frame index + 1) / fps`, so the video track lasts exactly the planned frames and audio past it is trimmed.
  - "Failed while away" means: the writer failed (status `.failed` or an append returned false) in an attempt during which `pause()` was called. Such a failure deletes the file, calls `restart()` and begins a new attempt from frame 0, at most 8 times per export; if it is noticed while still paused, the restart waits for `resume()`. A writer failure in an attempt that was never paused is reported as an error. A 250 ms watchdog on the control queue also checks the writer status, and `resume()` checks it at once.
  - The writer checks the attempt's status both before and after each `next_video`/`next_audio` call, so a failure that lands during a long render is found by that pull (and, while paused, deferred to `resume()`). `VideoExportAttempt.forceFailure(_:)` marks an attempt failed exactly as AVAssetWriter reports a failure on its own threads; the tests use it to fail the writer at a chosen moment (paused with a render in flight, paused and idle, or unpaused with the only pull stuck so only the watchdog can see it), because in the simulator a backwards timestamp fails the writer only some frames later, and macOS never fails it.
  - `pause()` returns only after any `next_video`/`next_audio`/`next_gif` call in flight has returned and its frame was appended, so no rendering runs after the scene resigns active.
  - Threading contract for the Rust side: `next_video` and `next_audio` are called from two different serial queues and can run at the same time; `cancel()` can be called from the main thread while either is running. On success Swift calls `finish(None)`; on failure `finish(Some(message))`; on cancel only `cancel()` (no `finish`).
  - GIF memory: ImageIO's `CGImageDestination` keeps every added frame as uncompressed RGBA until `CGImageDestinationFinalize` (a reviewer measured about 2 MB per 960x540 frame on macOS: 310 MB after 150 frames, 697 MB after 450). The GIF writer therefore refuses, before the first pull, an export whose `frames × width × height × 4` exceeds half of `os_proc_available_memory()` (600 MB where the system reports 0, as in the simulator), with a message naming the size needed and asking for a smaller size or shorter range. `GifExportWriter.memoryEstimate(_:)`, `memoryBudget()` and `validate(_:memoryBudget:)` are internal API the export sheet can call can warn before the user taps Export.
  - GIF loop: the desktop's `GifSettings.repeat` (`Loop::Forever | Once | Times(n)`, shown as "Forever / Play once / Several times", n ≥ 2 plays in all) is not in `ExportInfo`. The writer takes a `GifRepeat` (`forever`, `once`, `times(n)`) and defaults to `forever`. ImageIO's `kCGImagePropertyGIFLoopCount` counts plays in all (checked: 0 writes NETSCAPE 0, 1 writes no NETSCAPE extension, 3 writes NETSCAPE 2), so `forever → 0`, `once → 1`, `times(n) → n`, which plays exactly n times. This matches the desktop's FFmpeg mapping (`-loop n−1`); the desktop's gifski mapping passes `--repeat n` (n repeats, so n + 1 plays), which looks like an off-by-one on the desktop.
  - Free space: export refuses to start when free space ("important usage" capacity) is below 500 MB plus the estimated file size, and says how much to free.
- **Alternatives:** a streaming GIF encoder on the Rust side (frames quantised and written as they arrive, as gifski does on the desktop) would remove the memory ceiling; it is a larger change for after M6. A fixed audio bitrate from the quality tier passed separately (needs a record change, desktop PR first per C.6); serialising every `ExportRun` call on one queue (simpler for Rust, but one input could starve the other's interleaving); restarting on any writer failure (would hide real encoder errors behind endless retries).
- **Consequences:** the Rust `ExportRun` must be safe to call from two threads at once and must treat `cancel()` as callable concurrently with a pull. If the audio bitrate should follow the quality tier, `ExportInfo` needs an `audio_bitrate` field and the writer reads it instead of the constant. The restart cap means a device that keeps failing ends in an error after 8 restarts rather than looping. For the GIF loop setting to reach the phone, `ExportInfo` needs a `gif_loop` (or `gif_loop_count: u32`, 0 = forever, 1 = once, n = n plays) field, added on the desktop first per C.6; the integrator then passes it as `ExportWriters.make(…, gifLoop:)`. Long or large GIFs are refused on the phone where the Mac would make them; the M6 device gate should include a ten-second GIF at the largest offered GIF size while watching memory.

## ADR-011: Shape of the `engine-log` event, and how the event hub delivers

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (it names `engine-log` but no
  payload) and D.5 ("Talking to Rust").
- **Context:** The desktop has no `engine-log` event. Events arrive on Rust threads and must reach
  SwiftUI on the main actor in the order Rust sent them.
- **Evidence:** engine/app/src emits no `engine-log`; `git show main:app/Sources/Bridge/EngineClient.swift`
  builds `Engine(cfg: cfg, events: sink)`; a review run showed an `AsyncStream` whose continuation
  the hub keeps does not terminate after `break` (`yield` still enqueued 255 slots). The tests
  `asyncStreamReceivesEvents`, `returningFromTheLoopUnregistersTheStream`,
  `cancellingTheConsumerUnregistersTheStream` and `droppedStreamThatWasNeverIteratedUnregisters`
  pin the fix.
- **Decision:** `engine-log` carries `{"level":"error|warn|info|debug|trace","target":"…",
  "message":"…"}`. Swift decodes it leniently: every key is optional, a bare JSON string is
  accepted as the message, and extra keys are ignored, so a change in the Rust log format never
  drops a line. `EngineEventHub` is a `@MainActor` class with a `nonisolated post(name:json:)`.
  It does not conform to the generated `EngineEvents`: the app shell (commit c404f48) already
  passes `EngineEventSink` (app/Sources/Bridge) to `Engine(cfg:events:)`, so the sink stays the
  one FFI entry point and EngineClient wires it once with
  `sink.subscribe { EngineEventHub.shared.post(name: $0, json: $1) }`.
  `post` decodes on the calling Rust thread and hops with `DispatchQueue.main.async`, which is
  FIFO, so delivery order matches send order. Subscribers use `subscribe { … }` (closure; cancel
  the returned subscription) or `events()` (an `EngineEventStream`: an AsyncSequence whose
  iterator holds a lease, so leaving the loop with `break`/`return` or cancelling the consuming
  task unregisters it; the hub never keeps a finished consumer's buffer alive). A payload that does not decode is
  logged with `os.Logger`, counted in `undecodable`, and not delivered. An unknown event name is
  delivered as `.other(name:payload:)`. `EngineEventHub.shared` is the app's instance.
- **Alternatives:** `Task { @MainActor in … }` per event (ordering not guaranteed); decoding on
  the main actor (adds JSON work to the UI thread for every `editor-frame`); the hub conforming
  to `EngineEvents` itself and replacing `EngineEventSink` (two entry points during the merge;
  the sink's raw subscribers would go silent); returning a plain `AsyncStream` (the hub's
  retained continuation keeps it alive after `break`, so it buffers up to 256 events forever).
- **Consequences:** Rust's `events.rs` should emit `engine-log` in this shape. Anything else
  still decodes, but the level shows as `info`.

## ADR-012: Names of the Rust-written JSON fixtures Swift checks

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 ("Decode fixtures",
  "Round-trip fixtures"), which names the folder (`rust/sc-mobile/tests/fixtures/<name>.json`)
  but not the names.
- **Context:** The Swift fixture test (`app/Tests/Engine/MirrorFixtureTests.swift`) decodes every
  `*.json` in the folder with the mirror its name maps to, and fails on a name it does not know.
  The Rust tests that write fixtures need the same table.
- **Decision:** A fixture file is `<key>[.<variant>].json`. The variant, which is anything after
  the first `.`, lets one key have several examples (`export-state.done.json`). Files starting
  with `_` are skipped. Keys:
  - events, by event name: `editor-doc`, `editor-playhead`, `editor-frame`, `editor-media`,
    `export-state`, `export-progress`, `library-changed`, `engine-log` (decoded through
    `EngineEvent.decode`);
  - `Engine.app` replies: `app-<action>`: `app-library`, `app-library_item` (null allowed),
    `app-library_rename`, `app-poster` (a path string), `app-fonts`, `app-export_options`,
    `app-export_preset_save`, `app-export_preset_delete`, `app-recovery` (array of recovery
    reports);
  - `EditorSession.call` replies: `editor-<action>`: `editor-open`, `editor-state`,
    `editor-edit|undo|redo|seal|copy|cut|paste` (`DocUpdate`), `editor-play|pause`,
    `editor-silences`, `editor-rename` (string), `editor-background_image` (`Background`),
    `editor-fonts`, `editor-export_options`, `editor-export_estimate`;
  - `project` (a whole `project.json`, read-only);
  - round-trip fixtures, by Rust type name, decoded strictly, re-encoded and compared as trees:
    `roundtrip-TextItem`, `roundtrip-Redaction`, `roundtrip-Canvas`, `roundtrip-Background`
    (one variant file per background kind, e.g. `roundtrip-Background.radial.json`),
    `roundtrip-CameraKey`, `roundtrip-SegmentFraming`, `roundtrip-Speed`,
    `roundtrip-ExportSettings`, `roundtrip-EditOp`, `roundtrip-Doc`.
- **Alternatives:** one fixture per Swift type name (it couples the Rust tests to Swift names);
  skipping unknown names (a fixture nobody checks would hide drift).
- **Consequences:** The recording and add-tracks specs (G.1, docs/FFI_RECORDING.md) are not in
  the table yet: their Swift types belong to the capture stream. Adding them means one line each
  in `MirrorFixtureTests.table`. A Rust test that writes a new kind of fixture must add its key to
  the table in the same change.

## ADR-013: Swift JSON mirrors use the JSON key names, Int for counts, Int64 for times

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 and M1.3.
- **Context:** G.4 asks for Codable structs ported one-to-one from the TypeScript mirrors in
  `engine/ui/src/lib/{editor,text,types,exporting,appinfo}.ts`, but does not say how Swift names
  map to JSON keys, how wide non-time integers are, or what to call types whose TypeScript or Rust
  names clash with Swift or SwiftUI.
- **Evidence:** `.swift-format` turns `AlwaysUseLowerCamelCase` off. A `JSONDecoder` key strategy
  (`convertFromSnakeCase`) loses information on keys such as `size_1080` or `width_px_1080`, and it
  would also apply to the unknown keys a mirror keeps. SwiftUI declares `Canvas` and `Edge`, and
  Swift declares `Encoder`.
- **Decision:** Stored properties use the JSON key exactly (`start_tl_ns`, `corner_radius`), so the
  TypeScript mirrors stay the naming reference and no key strategy is used. There are two keyword
  exceptions: `TextAnim.in_` (JSON `in`) and `GifSettings.repeat_` (JSON `repeat`). Enum cases are
  lowerCamelCase with the JSON string as the raw value (`.rect16x9 = "rect_16_9"`,
  `.r9x16 = "9:16"`). Every `*_ns` field and every other i64 time is `Int64`. Other integers
  (u32, i32, u16, u8, u64 counts and sizes) are `Int`. f64 is `Double`. Renamed types:
  sc_core `Canvas` becomes `ProjectCanvas` (the TypeScript name), `Edge` becomes `TrimEdge`,
  sc_export `Encoder` becomes `ExportEncoder`, `Format` becomes `ExportFormat`, project `Track`
  becomes `RecordingTrack` (`Track` is the edit model's screen/camera), the export DTOs become
  `ExportStateDto` and `ExportProgressDto`, and `LibraryItem` is a typealias of
  `ProjectSummary`. Every mirror type is declared `nonisolated` because the app target defaults
  to MainActor isolation and events are decoded on Rust threads.
- **Alternatives:** camelCase properties with explicit CodingKeys raw values (more code, and the
  names no longer match the TypeScript, which other streams read as the reference);
  `convertFromSnakeCase` (lossy, see Evidence); `UInt32` for u32 fields (exact, but awkward in UI
  arithmetic, and Rust rejects out-of-range values anyway).
- **Consequences:** Swift code that touches these types reads like the TypeScript. Negative or
  over-wide values in `Int` fields would be rejected by Rust when sent back. Today only `Speed`,
  `layer`, `weight`, `fps` and the GIF numbers are sent back.

## ADR-014: Unknown keys survive in an `extra` bag; round-trip tests decode strictly

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 and trap 14.
- **Context:** Rust structs in `sc_core::project` flatten unknown keys into `extra`, so a newer
  field survives a rewrite. A Swift mirror that drops unknown keys would erase that field when it
  sends a value back inside an `EditOp` (`upsert_text`, `set_canvas`, `set_camera_key`, …). G.4
  also needs a missing Swift field to fail the round-trip test, but a bag that silently keeps the
  field would hide it.
- **Evidence:** engine/crates/core/src/project.rs (every struct has `#[serde(flatten)] extra`,
  except `Speed`); engine/crates/export/src/settings.rs (`ExportSettings` and `GifSettings` are
  `#[serde(default)]` with no `extra`, so Rust drops unknown keys there too).
- **Decision:** Each mirror of a Rust struct with `extra` has `var extra: JSONObject = [:]` and a
  hand-written `init(from:)`/`encode(to:)`. These read the named keys, put every other key in
  `extra` (through `JSONExtra`) and write it back beside the named keys. The keys the plan stores
  in `extra` are explicit optional fields: `TextItem.caption`, `Output.captions`,
  `Recording.ios` and `ProjectV1.imported_from`. Decoding with
  `EngineJSON.decoder(strict: true)` makes `JSONExtra` throw on any unknown key, and every
  round-trip check (hand samples now, Rust fixtures later) decodes strictly. A forgotten field
  therefore fails with "TextStyle has no Swift field for [letter_spacing]". On types without
  `extra` (`ExportSettings`, `Speed`, the tagged enums) a forgotten field fails the tree
  comparison instead. Both cases were proved by deleting a field. `ProjectV1` and its recording
  types are read-only mirrors with synthesized `Codable`: they ignore unknown keys, because Swift
  never writes `project.json`.
- **Alternatives:** dropping unknown keys (breaks trap 14); keeping the raw JSON beside each value
  and patching it (more code, and it cannot express edits to named fields); macros (need a Swift
  package, which C.3 forbids).
- **Consequences:** Adding a field to a Rust struct with `extra` makes the strict round-trip test
  fail until the Swift mirror names it. The app keeps working in the meantime, because the value
  rides in `extra`.

## ADR-015: How `set_active(false)` parks GPU work, and what the layer handshake looks like

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md D.4 (`editor_render.rs` "active gate"), D.6 (resign active, memory warning) and G.2 (`attach_layer`, `detach_layer`).
- **Context:** D.4 asks for an "active gate on the existing Condvar that parks the thread" and D.6 for `set_active(false)` to return only after the render thread is parked, playback paused and autosave flushed. G.2 makes `attach_layer` create the surface on the render thread and `detach_layer` synchronous. The desktop has no equivalent: its render thread never stops and its layer comes from Tauri. Two other threads also touch the GPU: the editor's thumbnail thread (`editor_media.rs`) and the Library poster (`library::poster`).
- **Evidence:** Part J "GPU in background": command buffers fail once the app is in the background; trap 16. The desktop's `wait()` notifies the session Condvar without the lock, so a wake-up between the check and the wait is lost (harmless on the desktop, a stall for a synchronous handshake).
- **Decision:** The engine keeps an `active` flag. Requests to the render thread (attach, detach, resize, activate, deactivate, memory warning) bump an `epoch` counter and notify the session Condvar while holding the session lock; the thread re-reads the counter under that lock before every wait, so none is lost. The thread answers on a second Condvar paired with a `LayerState` mutex: `applied` (the newest attach or detach it acted on), `taking` (the newest request whose pointer it has read), `error`, `parked`, `park_req`/`park_ack` and `alive`. While inactive the thread parks (no compose, no present), keeps running the 400 ms autosave, and still services attach and detach. `set_active(false)` sets the flag, pauses, saves, bumps `park_req`, then waits until the thread has copied that number into `park_ack` from its parked branch (at most 5 s, logged on timeout), so a quick resign/active/resign never returns on a park left over from the previous background; `set_active(true)` clears `parked`. After that wait, then takes and releases a `gpu` mutex that the thumbnail thread and `poster` hold around each render and check the flag under, so no render starts after it returns. `memory_warning` drops the loudness cache and has the render thread reopen its decoders.
- **Alternatives:** Folding the flag into the session mutex (changes every ported function that locks the session); joining and respawning the render thread on each background (slow, and the Compositor and surface would be rebuilt every time); not gating thumbnails (a background GPU submission can get the app killed).
  A memory warning that arrives while playing waits for the next paused pass (the flag is cleared only when the trim is applied).
  If `attach_layer` times out before the thread has read the request, the request is withdrawn under the `layer` lock (`want = None`, `serial` bumped), so a surface is never made later from a pointer Swift was told did not attach. If the thread has already read the pointer (`taking >= serial`), attach keeps waiting for the real result instead of returning, because the thread may be inside `metal_layer_surface` with that pointer (wgpu retains the layer only once that call has run).
- **Consequences:** `set_active(false)` costs at most one in-flight frame or thumbnail. `poster` fails while inactive; Swift retries when active. Attach returns an error if the render thread does not pick the request up within 5 s, and then holds no reference to the layer; once picked up it returns the real result. Detach waits at most 5 s and logs on timeout (the surface retains the layer, so a late drop is not a use-after-free).

## ADR-016: The demo project and one decoder for `.mov` and `.sctrk`

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md M1.2 and G.2 (`Engine::new` decoder).
- **Context:** M1.2 asks for a synthetic two-track project with a click track that the real app opens and plays on the simulator and devices and that host tests can make. HEVC encoding may be missing in the simulator. Host tests also use synthetic `.sctrk` tracks, which AVFoundation cannot read.
- **Evidence:** `sc_av_apple::writers()` takes CPU NV12 frames and f32 audio (`copy_frame`, `F32Interleaved`); its inputs expect real-time data and answer `NotReady` while busy. Generating 1280×720 frames pixel by pixel in an unoptimized build took 34 s for 4 s of video under load; row fills take 20 ms.
- **Decision:** `Engine::new` uses a `ProjectDecoder` that sends `.sctrk` files to `SctrkDecoder` and everything else to `sc_av_apple::decoder()`. `debug_make_demo` (debug builds) writes `screen-000` (1280×720, 30 fps; the top band flashes white on each click, a bar sweeps once a second) and `mic` (48 kHz mono, a 30 ms 1 kHz click at every second) and optionally `camera` (480×480, `camera: true`), as `mov_fragmented` through AVFoundation with HEVC, then H.264, then `.sctrk` if a writer fails (in the iOS simulator, `cfg(target_env = "sim")`, H.264 is tried first); `sctrk: true` forces the synthetic format. The project is a normal finalized version-1 project with the default camera bubble and `recording.extra.ios = {"origin": "demo"}`. Appends retry on `NotReady` for up to 10 s.
- **Alternatives:** Only `.sctrk` (would not exercise the AVFoundation reader the phone uses for every real project); writing the demo from Swift (Swift must not write `project.json`).
  The default length is 6 s.
- **Evidence (simulator, 2026-12-01):** the `demo` test binary built for `aarch64-apple-ios-sim` and run with `xcrun simctl spawn sc-session` passes (make, probe, mix, decode, open in the editor, play past 1 s). With HEVC first the simulator's encoder works but is software and took 36.9 s for a 4 s demo with camera (and logs "unrecognised property key"); with H.264 first it took 5.9 s. The macOS host writes HEVC (3.8 s for the same demo).
- **Consequences:** A host test proves the clicks land within 25 ms of each second and the flash is on the click frame; the demo takes about real time to write (6 s by default, longer for `seconds`). Demo projects made in the simulator are H.264; on a device and on the Mac they are HEVC. `debug_make_demo` blocks the calling actor while it writes, so `-scDemo 1` should run it off the main actor (the `EngineClient` actor already is).

## ADR-017: `editor-frame` coordinates are drawable pixels on the phone

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (`attach_layer`) and D.4 (`editor_render.rs` keeps the `editor-frame` JSON).
- **Context:** The desktop reports `editor-frame` rectangles and text quads in page points, dividing pixels by the window's scale factor, and places the canvas inside a `rect` the page sends with the `rect` action. G.2 removes `rect` and gives `attach_layer(layer, width_px, height_px)` no scale factor.
- **Evidence:** engine/app/src/editor_render.rs divides by `scale` from `StagePage`; the G.2 signature carries only pixel sizes.
- **Decision:** On the phone the whole attached layer is the preview: the canvas is the largest even-sized rectangle of the project's shape inside the drawable, centred, and every `editor-frame` coordinate is in drawable pixels (scale 1). The JSON keys and shapes are the desktop's. Swift divides by the layer's `contentsScale` to place overlays.
- **Alternatives:** Adding a scale argument to `attach_layer` (changes the frozen G.2 signature); reading `contentsScale` from the layer in Rust (needs objc2 in `sc-mobile`, a new direct dependency).
- **Consequences:** The Swift mirror of `EditorFrame` is unchanged; only the unit differs, and FFI.md says so.

## ADR-018: `engine-log` from a hand-written `tracing` subscriber

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (`engine-log` event).
- **Context:** G.2 names an `engine-log` event without a payload. The engine crates and the ported session code log with `tracing`; `tracing-subscriber` is not a dependency of `sc-mobile` and C.3 forbids adding one.
- **Evidence:** `tracing` exposes the `Subscriber` and `field::Visit` traits itself.
- **Decision:** `Engine::new` installs (once per process) a small global subscriber that forwards every event at info level or above as `engine-log` `{level, target, message}` to the newest engine's callback; structured fields are appended to the message as `key=value`. Spans are ignored.
- **Alternatives:** Only explicit `emit("engine-log")` calls (loses every engine-crate warning); adding `tracing-subscriber` (new dependency).
- **Consequences:** Swift can route `engine-log` to `os_log` and the Lab screen. Debug and trace levels are dropped at the source.

## ADR-019: How the G.4 fixtures are generated and kept stable

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4.
- **Context:** G.4 wants real examples of every event payload and action result, and exhaustive round-trip values, written by Rust tests and committed for the Swift tests. Real replies contain temporary paths, random UUIDs and clock readings, so naive regeneration would change the committed files on every run.
- **Evidence:** `rust/sc-mobile/tests/json_fixtures.rs`; two consecutive runs leave every fixture byte-identical.
- **Decision:** The decode fixtures come from a real engine over synthetic `.sctrk` projects (on macOS the `editor-frame` comes from a real `CAMetalLayer` created through the Objective-C runtime in the test). Before writing, the test maps machine paths to `/var/mobile/Containers/Data/Application/APP/{Documents,Library/Application Support,tmp}`, UUIDs to `00000000-0000-4000-8000-00000000000N` in order of appearance, and `modified_s`, `bytes`, `created_at`, `first_frame_ms`, `frames_presented` (and one `pause` playhead) to fixed values; a file is rewritten only when its text changes. `export-state` and `export-progress` examples come from the `dto.rs` functions for every variant until the export port emits them. Round-trip values are exhaustive struct literals in `tests/common/full.rs`; their `extra` maps are empty except the plan-named `caption` key on a text item. One example per `EditOp` is written as `roundtrip-editop-*.json`. File names: `app-<action>`, `editor-<action>`, `event-<name>[-variant]`, `roundtrip-<type>[-variant]`.
- **Alternatives:** Hand-written fixtures (drift from the real code); writing on every run (dirty worktree).
- **Consequences:** `cargo test -p sc-mobile` regenerates the fixtures; a diff in `tests/fixtures/` after an engine bump shows exactly what the Swift mirrors must follow.

## ADR-020: Library and editor files the desktop served over `sc://`

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (`poster` in `Engine::app`) and D.4 (`library.rs`, `about.rs`).
- **Context:** The desktop UI loads posters, timeline thumbnails and waveforms through the `sc://poster`, `sc://thumb`, `sc://cthumb` and `sc://peaks` protocol (engine/app/src/protocol.rs), which D.4 does not port. G.2 lists `poster` as an app action without a reply shape. The desktop's `library` reply has `free_bytes` from the platform layer, which `sc-mobile` does not have.
- **Evidence:** protocol.rs `editor_file` and the poster branch; `about.rs` `library` uses `platform.free_disk_bytes`.
- **Decision:** `app("poster", {name})` renders (or reuses) `<dir>/thumbs/poster-v1.png` and replies `{"path": …}`. Thumbnails and waveforms are read by Swift straight from `<dir>/thumbs/` under the desktop's file names, using the `step_ms`/`count`/`ready` of the `editor-media` events. `library.free_bytes` is always `null`; Swift reads the volume's available capacity itself. `library_trash` deletes with `remove_dir_all` after a `ProjectLock` check, as D.4 says. Two read-only actions are added: `recovery_report` (the launch scan, desktop command `recovery_report`) and `default_camera_key` (desktop `settings.rs`).
- **Alternatives:** Returning PNG bytes over the FFI (copies, and Swift would cache them again); computing free space in Rust (needs `libc` as a direct dependency of `sc-mobile`).
- **Consequences:** Swift owns image caching. The file names stay shared with the Mac, so a copied project's caches stay valid.

## ADR-021: The export store on the phone

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md D.4 (`exports.rs`) and G.2 (format whitelist, `export_options` in `Engine::app`).
- **Context:** The desktop's `export_options` needs an open editor and reports encoder availability from an FFmpeg probe and `gifski`, neither of which exist on the phone. G.2 lists `export_options` as an app action and allows only MP4/MOV with H.264 or HEVC plus AAC, and GIF.
- **Evidence:** engine/app/src/exports.rs `availability` and `export_action`; `ExportSettings::for_format(Mov)` is ProRes with PCM.
- **Decision:** `export_options` takes an optional `name` (a Library folder) and falls back to the open editor's project. `available.video` is true for `h264` and `hevc` (both `best` and `fast`: AVFoundation is the only encoder), false for the rest, and `gifski` is false. A `formats` key lists `mp4`, `mov`, `gif`. `export_estimate` and `start_export` reject anything outside the whitelist (AAC or no sound) with a sentence naming what is allowed, so the desktop's MOV default (ProRes + PCM) is refused until Swift picks H.264 or HEVC and AAC. `export_estimate` accepts an optional `out_path` so the estimate names the file Swift will write. The store stays `data_dir/export.json` without folder bookmarks.
- **Alternatives:** A phone-only settings type (a second schema Swift must mirror); silently mapping ProRes to HEVC (surprises a user who chose a desktop preset).
- **Consequences:** The Swift export sheet must set MOV's codecs itself; desktop presets copied to the phone that use other formats fail with a clear message.

## ADR-022: Timeline lanes on iPhone and iPad

- **Status:** Proposed (timeline stream, 2026-12-01)
- **Context:** The desktop timeline shows a screen lane with the system-audio (or main) waveform
  painted inside each clip, a camera lane with the microphone waveform inside it, a text lane and,
  when there are any, a blur lane. docs/PLAN.md D.8 asks for a compact iPhone timeline and, in
  regular width, "a taller timeline across the bottom showing every lane at once (text, blur,
  video, camera, audio waveforms)". The plan does not say which lanes the compact layout shows.
- **Evidence:** Timeline.svelte `paint()` draws peaks in the bottom 16 px of each 64 px clip;
  Editor.svelte passes `peaks={overlay ? systemPeaks : peaks}` and `cameraPeaks={micPeaks}`;
  docs/PLAN.md D.8 Editor row.
- **Decision:**
  - Sound gets its own lanes (`TimelineAudioLane`, one per track with peaks), drawn under the
    clips of the track it plays with (`follows: .main` or `.camera`), so a 56-point video lane
    shows thumbnails only and waveforms are tall enough to read. Tapping a waveform selects the
    clip it belongs to.
  - Compact (horizontal size class compact): the video lane and one sound lane (the first that
    follows the main track), plus the lane of `focusLane` (set by the open tool) or, when that is
    nil, the lane of the current selection (text, blur or camera).
  - Tall (regular width): a header column with lane names, then text, blur (only when there are
    blur boxes, as on the desktop), video, camera (when the project has one), then every sound lane.
  - Lane heights holding text (ruler, text and blur rows, header column) scale with Dynamic Type;
    video and sound lanes keep fixed heights. Ruler labels spread further apart at large sizes.
  - The view model (`TimelineModel`) is independent of the engine mirrors; the editor maps `Doc`,
    `editor-media` thumbnails and peaks onto it. Blur boxes become one item per appearance through
    `TimelineSpanItem.blurItems` (the desktop's `onTimeline`).
- **Alternatives:** Waveforms inside clips as on the desktop (too short on a phone at 56 points);
  every lane on the phone (too tall next to the preview); a lane picker control (one more control;
  the selection and the open tool already say which lane matters).
- **Consequences:** The integrator sets `focusLane` when a tool opens and supplies thumbnails
  through `TimelineView.thumbnail`. Layout switches on the size class, never on device type.

## ADR-023: Timeline touch interaction rules

- **Status:** Proposed (timeline stream, 2026-12-01)
- **Context:** docs/PLAN.md D.8 and M3.2 say to port the pixel/time maths and snapping from
  `engine/ui/src/lib/editor.ts` and to handle pan, pinch, tap, long-press and drag in one custom
  `UIView`. The desktop timeline (`engine/ui/src/components/editor/Timeline.svelte`) is built for a
  mouse: any clip edge is a trim handle 8 px wide, a press on a clip starts a move, the wheel
  scrolls, and snapping uses an 8 px radius. A finger is far less precise, and a one-finger drag on
  a touch screen has to scroll.
- **Evidence:** Timeline.svelte `onEdgeDown` (8 px `.edge` spans), `snapped()` (`8 / pxPerSec`),
  `onClipDown` (press-and-drag moves), `onwheel` (Ctrl/⌘-wheel zoom about the pointer);
  docs/PLAN.md D.8 rule "hit targets are at least 44 by 44 points".
- **Decision:**
  - Every formula is ported unchanged into `TimelineMath` (Int64 nanoseconds; `Math.floor` and
    `Math.round` reproduced with `floorDiv`/`roundDiv`/`jsRound`). `wholeNs` is not ported: all
    times are `Int64` already.
  - One-finger drag scrolls (with deceleration), unless it starts on the ruler or within 12 points
    of the playhead (scrub), on an edge of a selected clip (trim), or on a selected text or blur
    item (move or retime it). A scrub does not snap to the playhead: the editor echoes each scrub
    position back as the playhead, and snapping to it would hold the playhead still and tick the
    haptic on every step.
  - Only a selected clip's edges trim. Each edge grabs touches 22 points inside and 22 outside it
    (at most a third of the clip's width inside), so the target is 44 points wide; drawn handles
    and a check badge show what is selected.
  - Touch targets are at least 44 by 44 points (D.8): text and blur rows and sound lanes are 44
    points tall (rows grow further with Dynamic Type), the drawn bar is 4 points shorter and the
    hit band covers the whole row. An item drawn narrower than 44 points still takes touches
    44 points wide around its centre when no other item is under the finger, and VoiceOver uses
    that 44-point rectangle as its frame. The desktop's 26 and 30 px rows do not carry over.
  - Reordering is long-press (0.35 s) then drag, as the plan says; with the screen and camera
    unlinked the same gesture slides the clip (`slide_clip`), as the desktop drag does. The long
    press only begins on the body of a clip, sound, text or blur item; on the ruler, near the
    playhead, on an empty lane or on a selected item's edge it fails, so a held drag there still
    scrubs, scrolls or trims.
  - Thumbnails: the view asks its `thumbnail` closure at most once per index of a thumbnail set
    and keeps the image (an `NSCache`). The closure runs on the main thread while drawing, so it
    must return images already decoded in memory; the editor decodes thumbnail PNGs off the main
    thread and adds their indices to `TimelineThumbs.ready`.
  - The snap radius is 12 points rather than 8 px. A trim does not snap back onto the dragged
    edge's own starting position (the desktop includes it; with a finger it feels sticky). Each
    time a drag lands on a new snap target the view plays a `UISelectionFeedbackGenerator` tick.
  - Tap selects (⌘ or ⇧ with a hardware pointer toggles) and, on a clip or empty lane, seeks, like
    a desktop click. Pinch zooms about the centre of the fingers, clamped to the desktop's 2...600
    points per second.
  - VoiceOver: the playhead is adjustable by one ruler step; clips offer "Move earlier", "Move
    later" and "Trim start/end to playhead" custom actions, so no edit needs a drag.
- **Alternatives:** Desktop rules verbatim (8 px edges on every clip, press-drag to move): edges
  too small to hit and moves started by accident while scrolling. A `UIScrollView` for scrolling:
  ruled out by D.8.
- **Consequences:** Trimming takes two steps on touch (select, then drag an edge). The maths and its
  tests stay identical to the desktop, so a future desktop change ports line by line.

## ADR-024: Editor preview layer calls go through the EngineClient actor in a serial chain

- **Status:** Draft (layer-2 editor stream, 2026-12-01)
- **Context:** `attach_layer` blocks until the render thread has made the surface (up to 5 s) and
  `detach_layer` until it has dropped it (docs/FFI.md). D.5 lists only `seek`, `resize` and
  `set_active` as main-thread safe. `EngineClient` (Bridge, not owned by this stream) exposes no
  layer methods, and `MetalLayerView` reports attach, resize and detach from UIKit layout, which
  can happen before the session is open and in quick succession (a size change right after the
  first attach).
- **Evidence:** `rust/sc-mobile/src/editor.rs` `editor_attach_layer` waits on the render thread;
  `editor_resize` only updates a pending request, so a resize that reaches Rust before the attach
  it follows is lost. `MetalLayerView.detach()` is called from `didMoveToWindow(nil)` and from
  `dismantleUIView`, after which UIKit may release the view.
- **Decision:** An `extension EngineClient` in `Editor/EditorEngine.swift` adds
  `attachLayer(_:layer:widthPx:heightPx:)` and `detachLayer(_:)`, taking the session handle
  `openEditor` returned, so the blocking calls run on the actor like every other FFI call.
  `EditorModel` runs attach, resize and detach one after another in a single task chain, holding
  the `MetalLayerView` (and so its layer) in a keep-alive box until the call that uses it has
  returned. A layout before the session is open is remembered; the model re-attaches once the
  session is ready. `close()` waits for the chain, then closes the session.
- **Alternatives:** Calling `attachLayer` on the main thread (blocks the UI up to 5 s);
  detaching synchronously on the main thread (not listed as main-thread safe); editing
  `EngineClient` (owned by another stream; the integrator may move these two methods there).
- **Consequences:** The preview appears only after the session is open. On the simulator the
  first frame also waits for Metal shader compilation (about 20–30 s on a cold simulator), so
  screenshots wait 25 s; a device does not.

## ADR-025: Editor re-attach notification and launch route

- **Status:** Draft (layer-2 editor stream, 2026-12-02)
- **Context:** D.6 says the app-wide handler calls `setActive(true)`, `audioReset()` and
  re-attaches the preview on becoming active. The handler and the `-scScreen editor` route belong
  to the library (app shell) stream and are not in this worktree. The library stream's worktree
  defines `Notification.Name.scReattachPreview` = `"sc.reattachPreview"` in
  `Common/AppNotifications.swift`, posted by `AppLifecycle.didBecomeActive()` right after
  `setActive(true)`, and routes `-scScreen editor` to the newest project after `-scDemo 1` made
  the demo.
- **Evidence:** `.worktrees/library/app/Sources/Common/AppNotifications.swift`,
  `.worktrees/library/app/Sources/App/AppLifecycle.swift`, `AppModel.route(to:)` there.
- **Decision:** The editor observes `Notification.Name.editorReattachPreview`, declared in
  `Editor/EditorEngine.swift` with the same string `"sc.reattachPreview"`, so it works with the
  library's poster after the merge without a duplicate symbol; it then calls
  `MetalLayerView.reattach()`, which attaches again at the current size. The editor does not
  observe `UIApplication.didBecomeActiveNotification` itself, because an attach that reaches Rust
  before `setActive(true)` waits 5 s on the parked render thread. It does observe
  `UIApplication.didReceiveMemoryWarningNotification` to drop its own thumbnail cache (D.6 "drop
  Swift image caches"); the engine call is the app's. `EditorLaunchRoute(app:)` (debug only)
  stands in for the library's route while this stream is tested alone: it makes the demo
  project with `debug_make_demo` when `-scDemo 1` is given, otherwise opens the newest project.
  It is unused once the library's router is merged and may be deleted then. The UI tests also
  pass `-scFresh 1` (the library's "start with no projects" argument) so they start from a new
  demo after the merge too.
- **Alternatives:** Re-attaching from `scenePhase` inside the editor (ordering against the
  app-wide `setActive(true)` is not guaranteed); defining `scReattachPreview` here (two
  definitions of one symbol would not compile after the merge).
- **Consequences:** Until the merge the branch's `RootView` is the library stub, so
  `-scScreen editor` and the re-attach only work with the integrator's wiring (or the local test
  harness this stream used, described in its report).

## ADR-026: Touch range selection with Mark In / Mark Out; tool panels as one view each

- **Status:** Draft (layer-2 editor stream, 2026-12-01)
- **Context:** The desktop selects a timeline range with Shift-drag or the I and O keys. The
  timeline view (`Editor/Timeline`) has no range gesture; a plain drag already scrolls, scrubs or
  trims. M3.3 needs range delete; later streams need a place for their panels.
- **Evidence:** `engine/ui/src/routes/Editor.svelte` `case 'i'` / `case 'o'`; `TimelineView`
  gestures.
- **Decision:** The tool strip has Mark In and Mark Out buttons that set the range exactly as the
  desktop's I and O keys (`EditorEdits.markIn/markOut`), and Clear Range. Delete, Cut and Copy act
  on a non-empty range first, then on the selected clips, as on the desktop. Each tool panel is
  one SwiftUI view in `Editor/Panels/<Tool>Panel.swift` taking only `model: EditorModel`;
  `EditorPanel` switches on `EditorTool`. Compact width shows it in a sheet with detents
  `[.height(300), .medium, .large]` and background interaction up to medium; regular width shows
  the same view in the inspector column. Speed opens the Clip panel (speed and mute, the
  desktop inspector's Clip tab); Mute toggles directly from the strip.
- **Alternatives:** A two-finger drag for ranges (conflicts with pinch zoom); a single shared
  panels file (every later stream would edit it).
- **Consequences:** Later streams replace only their own panel file. Single-key and Command
  shortcuts other than ⌘E are left to M8.2, because a text field in the inspector would otherwise
  lose Space, ⌘Z and ⌘C to the editor.

## ADR-027: What the phone's export sheet offers, and how it hands the file over

- **Status:** Proposed (stream l2/export: D.8 Export row, M6.3, M6.4, M0.10 app side).
- **Context:** docs/PLAN.md D.8 lists the export sheet's contents (format, codec, size, quality,
  estimate, destination, progress with Cancel) and G.2 limits the phone to MP4 and MOV with H.264
  or HEVC plus AAC, and GIF. The desktop sheet (`engine/ui/src/components/editor/ExportSheet.svelte`)
  also offers WebM, WebP, ProRes, PCM/Opus/FLAC/ALAC audio, "No audio", a Best/Fast encoder switch,
  constant quality (CRF), gifski sliders, palette colours and dither, a "Made for" row with a
  vertical 9:16 destination that switches the frame, a folder chooser and a file-name template.
  The plan does not say which of these the phone keeps, where the file is written before it is
  handed to Photos or Files, or how the sheet is reached by the debug router.
- **Evidence:** `rust/sc-mobile/src/export_run.rs` `check_format` accepts MP4/MOV only with AAC
  (its host test `every_format_outside_the_whitelist_is_refused_before_planning` asserts that
  `none` is refused), while `exports.rs` `phone_format_ok` and docs/FFI.md also allow "no sound";
  `start_export` runs both, so "no sound" fails at start. `video_bitrate` turns quality tiers,
  a size limit (via `plan`'s `target_bitrate`) and a custom kbps into an average bitrate, but a
  CRF has no meaning for AVAssetWriter (it falls back to the Balanced bitrate). `availability()`
  reports `best` and `fast` alike for H.264 and HEVC and `gifski: false`. `GifExportWriter`
  (ImageIO) ignores colours, dither and the gifski sliders. ExportInfo carries no audio bitrate.
  The simulator renders a 640×360 export at about 0.7 s per frame while the build machine is
  heavily loaded (M0.10 integration test), so device speed is a gate item, not an agent claim.
- **Decision:**
  - Formats MP4, MOV, GIF (segmented control; a menu at accessibility text sizes). Video codec
    H.264 or HEVC; audio is always AAC (G.2 "plus AAC"; no "No audio" choice until
    `check_format` and `phone_format_ok` agree). MOV starts as H.264 + AAC (the desktop's
    ProRes + PCM default cannot be written).
  - Quality: Small, Balanced, High, Size Limit (MB) and Custom Bitrate (kbps). CRF is not offered;
    a stored CRF becomes 8,000 kbps. No Best/Fast switch: every phone encoder is AVFoundation's;
    settings are always sent with `encoder: "best"`. GIF shows Loop (Forever, Play once, Several
    times with a count) and always sends `gif.mode: "palette"` (the desktop sheet makes the same
    switch when gifski is missing). Colours, dither and gifski sliders are not shown.
  - Frame rates are the desktop lists, cut to those not above the project's recording rate
    (the desktop disables them; a menu cannot show disabled rows reliably). Sizes are the desktop
    list plus Custom (width/height kept to the frame's ratio, with Allow upscaling).
  - "Made for": Email, Slack & Teams, YouTube and GIF from the desktop's DESTINATIONS, with their
    hints. The vertical "TikTok, Reels & Shorts" entry is left out because it changes the frame,
    which belongs to the editor's Frame tool.
  - Estimate: the desktop's wording ("1280 × 720 · 30 fps · about 41 KB–149 KB · about 1 s"),
    the engine's `less_compatible` note, plus two phone blockers that disable Export: H.264 over
    4096 px on the long side (the hardware encoder's limit; the engine only flags it for `fast`)
    and a GIF over `GifExportWriter`'s memory budget.
  - AAC bitrate: `audio_kbps` when set; for Size Limit the share sc_export's `target_bitrate`
    gives audio (48/96/128 kbps); otherwise the desktop's 128/160/256 kbps by tier; clamped to
    64–320 kbps for AVFoundation's encoder. Passed to the writer through a new
    `ExportWriters.make(…, audioBitrate:)` parameter.
  - The file is written to `<tmp>/simple-capture/exports/<plan file name>` (the name comes from
    the estimate's `file`, so the `{title}` template still names it). Photos: add-only access,
    then the temporary file is deleted; "Saved to Photos". Files: the existing document picker
    (copy); cancelling the picker keeps the file and offers "Save to Files…" again; "Saved to
    Files". Closing the sheet deletes any leftover file. The file-name field is shown only for
    Files.
  - Per-format memory and presets are the engine's (`start_export` remembers the settings per
    format; `export_preset_save` / `export_preset_delete`); the sheet opens with `last_format` as
    it was last used, and a preset from a format the phone does not write is brought into the
    whitelist when applied.
  - Lifecycle: the sheet pauses the writer on `UIApplication.willResignActiveNotification`
    (posted synchronously, before the scene stops being active; a SwiftUI `scenePhase` change
    arrives later) and resumes it on `didBecomeActiveNotification`; `pause()` returns once no
    frame is being rendered or appended (trap 16). The writer restarts from frame 0 after a
    failure while away (exportw ADR). The idle timer is off while exporting; the sheet cannot be
    swiped away while exporting.
  - If the sheet opened the project in the editor session it closes it again when it goes away.
  - Debug launch arguments: `-scExportTo tmp` sends the finished file to
    `<tmp>/simple-capture/exported/` (UI tests); `-scExportPhase progress|done|failed` shows a
    state with fixed numbers (screenshots). Both are parsed in `ExportLaunchOptions` so
    `LaunchArguments` does not change. `-scScreen export` itself is the app router's (Library
    stream): it presents `ExportSheet(app:projectDir:onDone:)` on the newest project.
  - The Lab's Export self-test (M0.10) stays the Lab's own runner; the sheet adds no second probe.
- **Alternatives:** offering every desktop control and letting Rust refuse (confusing errors);
  writing the export straight into Documents (it would show in the Files app's project folder
  and in Finder's file sharing next to projects); a separate "Share" destination through the
  share sheet (not in the plan's D.8 list).
- **Consequences:** a phone export never has "no sound" until the two Rust checks agree (one line
  in `export_run.rs` `check_format` and its test, or a docs/FFI.md change). If `ExportInfo` grows
  an audio bitrate, the sheet's own computation goes away.

## ADR-028: Import re-encode and "Add yourself afterward" choices the plan leaves open

- **Status:** Accepted (agent draft, layer-2 import stream; numbered by the integrator).
- **Context:** docs/PLAN.md D.7, D.8, G.1 (import rows), G.3 (last bullet), M7.1, M7.2, M7.4 and
  traps 9 and 10 fix what import and Add Yourself must produce but leave open: the output frame
  rate and size, how timestamps are re-based, the project title, what happens to a failed
  import, how Photos' screen-recording subtype is read without a Photos permission, what the
  player plays during Add Yourself, and how the start host time is chosen. The desktop app has
  no import or add-yourself feature to copy.
- **Evidence:** `AVVideoComposition` renders at `frameDuration` and converts colour to the
  composition's primaries, transfer function and matrix, tone-mapping HDR when they are SDR
  BT.709. `AVMutableVideoComposition` and its instruction classes are deprecated in the iOS 26
  SDK (the deployment target), so the `AVVideoComposition.Configuration` API is used.
  `PHAsset.fetchAssets(withLocalIdentifiers:)` returns nothing without Photos read access; the
  photo picker gives an item identifier only with `photoLibrary: .shared()`. A phone project's
  track files all have file time equal to recording time (G.3; docs/adr-drafts/assemble-offsets.md).
  The simulator tests in app/Tests/Import and app/Tests/AddYourself exercise every rule below.
- **Decision:**
  1. **Constant frame rate.** Imports come out at the clip's nominal rate rounded to a whole
     number, clamped to 1…60 (30 when unknown). Variable-rate screen recordings become 60 fps;
     slow-motion clips play at 60.
  2. **Size.** The upright size of the clip (the `preferredTransform` applied and moved back to
     the origin), rounded down to even numbers, scaled down so the long side is at most 3840
     (4K UHD). `ScreenSettings.resolution` stays `native`.
  3. **Colour.** The composition carries BT.709 primaries, transfer function and matrix; the
     reader asks for `420v`; every frame is tagged BT.709 before the HEVC `TrackWriter`. HDR is
     tone-mapped by AVFoundation.
  4. **Timestamps.** The first video frame's time is file time zero for both tracks; audio
     before it is trimmed. The reader's time range ends at the video track's end, which is the
     project's length. `t0_host_ns` is the host time when the re-encode started (it has no other
     meaning for an import).
  5. **Audio.** Every audio track mixed by `AVAssetReaderAudioMixOutput` to 48 kHz stereo float
     LPCM, written by the AAC `TrackWriter` (`device_audio`, 192 kbit/s). A clip without sound
     has no `device_audio` track.
  6. **Title.** Imported projects are titled "Screen recording" or "Video".
  7. **Failure.** A failed or cancelled import calls `recording_discard`, so nothing is left for
     the recovery scan. Leaving the app during an import cancels it with a message (the encoder
     cannot run in the background).
  8. **Free space.** The export rule (`ExportSpaceCheck`): 500 MB plus the estimated size of the
     re-encoded tracks (recorder bitrate × length), with the shortfall in the message.
  9. **Screen recording or video.** Photos' `videoScreenRecording` subtype decides when the app
     already has Photos read access; otherwise the button the user chose. The app never asks for
     Photos read access for this.
  10. **Add Yourself playback.** The player plays an `AVMutableComposition` of the main video and
      every playable sound track, each inserted at its own file time, over the whole recording
      (not the edited timeline: tracks are in recording time). `.sctrk` projects cannot be played.
  11. **Start time.** `T` = now + 350 ms after the camera has started and the player has
      prerolled; `recorder.arm(t0 = T)` then `setRate(1, time: .zero, atHostTime: T)`. Samples
      before `T` and after `T + clip length` are dropped. Stop is allowed early.
  12. **Headphones.** Wired, Bluetooth A2DP, LE and HFP outputs count as headphones. The audio
      session is play-and-record (`.videoRecording`, A2DP allowed) during the take and restored
      after; a route change during the take re-applies the rule at once.
  13. **Simulator.** The synthetic source at 288×512 stands in for the front camera.
  14. **Leaving the app during Add Yourself** stops the take and adds what was recorded (as a
      recording does on "scene entered background", D.6); a camera interruption does the same.
- **Alternatives:** Keeping the clip's own frame timing (variable rate): rejected, the plan asks
  for constant project conventions. A custom compositor for tone mapping: unnecessary.
  `AVAssetExportSession`: cannot write through the recorder's `TrackWriter`. Asking for Photos
  read access to detect screen recordings: the plan says no Photos permission.
- **Consequences:** Imports always cost a full re-encode (slow for long 4K clips; a ★ gate item).
  Add Yourself records against the unedited recording.

## ADR-029: How the Lab measures the audio clock, export, decode and two cameras

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md M0.9 to M0.12 and D.3 "Lab".
- **Context:** The plan gives each Lab item a pass criterion but not how to measure it unattended
  on a phone, where the results go, or what the simulator does.
- **Evidence:** `editor-playhead` events carry only `{tl_ns, playing}` and reach Swift through
  the event hub's hop to the main queue, so each reading carries delivery jitter of a few
  milliseconds. The demo maker writes real `.mov` tracks at about real time in the simulator but
  `.sctrk` tracks at once (`sctrk: true`). `ExportSettings.forFormat(.mp4)` with
  `size: .long(1920)` and `upscale: true` plans 1920×1080 from the 1280×720 demo.
  `EditorSession.start_export` remembers the settings in the export store. The simulator has no
  cameras.
- **Decision:**
  (1) Audio clock: a `.sctrk` demo of the run length plus 3 s, `AVAudioSession` category
  `.playback` and active, `audio_reset()`, `play` from 0; every `editor-playhead` with
  `playing: true` is stamped with `DispatchTime` on arrival. Each reading's error is (playhead
  moved) − (wall clock moved) since the first reading; readings are grouped into one-second
  windows and the drift is the largest distance between a window's median and the first
  window's (PASS within ±20 ms, with at least 5 readings a second). The 95th percentile of
  readings around their window's median is shown as jitter, for information.
  (2) Export: a real `.mov` demo (6 s in quick mode, 20 s otherwise), MP4/H.264/AAC at 30 fps,
  1080p on a device and the demo's own 720p in the simulator, through `ExportRun`,
  `ExportRunSource` and `ExportWriters.make`; speed is planned duration ÷ wall time from writer
  start to completion. The file is checked with `AVURLAsset` against `ExportRun.info()`. The demo
  project and the file are deleted afterwards. The "frame 0 within 4/255 of the engine's RGBA
  render" check of M0.10 is not part of the item yet (no RGBA render of a single export frame is
  exposed to Swift).
  (3) Decode: 300 synthetic frames (`SyntheticFrameCode`, 30 fps, 10 s) written through the
  recording `TrackWriter` (HEVC, BT.709) at 1920×1080 on a device and 640×360 in the simulator,
  then `lab_decode(path)` in `lab.rs` opens it with `sc_av_apple::decoder()` and reads every
  frame; PASS when all 300 decode at 30 fps or more. Peak memory (`phys_footprint`, sampled every
  50 ms) is shown for information. `lab_decode` and `text_smoke` are free functions that touch no
  engine state, so the Lab calls them from a detached task rather than through `EngineClient`.
  (4) Two cameras: `CameraCaptureSource(.both, microphone, 30 fps)` through the real `Recorder`
  and `EngineRecordingBackend`; hardware cost read right after start, the worst thermal state
  sampled every second, track durations from `AVURLAsset` on each file in `tracks/`, frames and
  dropped counts from the recorder's result. The take is deleted afterwards. In the simulator the
  item reports NEEDS A DEVICE without running.
  (5) Results: every run writes `Documents/Lab/<yyyy-MM-dd HH.mm.ss> <item or all>.json` (app
  version, build, device model, iOS version, quick mode and each result with its numbers),
  visible in the Files app.
  (6) Quick mode shortens Audio clock and Two cameras to 10 s and Export to a 6 s demo;
  `-scLab <item|all>` runs in quick mode.
- **Alternatives:** Polling `state` for `playhead_tl_ns` (also crosses an actor hop, and blocks the
  actor); a Rust-side wall-clock stamp in the event (changes a shared JSON shape, C.6); writing the
  decode clip with the engine's Rust writers (the brief asks for TrackWriter/AVAssetWriter).
- **Consequences:** The Export item changes the remembered export settings (as any export does).
  The thermal criterion of M0.12 ("below serious after 5 minutes") is checked over the run length
  only; the owner runs the full 60 s item five times or records for 5 minutes on the Record
  screen to cover it.

## ADR-030: The Lab's Render item draws its own 60 fps pattern instead of playing the demo

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md M0.8 (Spike S5, Lab item "Render").
- **Context:** M0.8 asks for "an animated test pattern at 60 fps through the engine's compositor
  into the Metal view of G.2" and the layer-2 brief passes at 55 fps or more for 5 s. The
  suggested simplest path was to open the demo project in an `EditorSession`, attach the layer
  and play.
- **Evidence:** The demo project (`debug_make_demo`, `rust/sc-mobile/src/engine.rs`) is 30 fps
  (`demo::FPS = 30`) and the editor's render loop (`editor_render.rs`) draws a new frame only when
  the shown frame index `tl * fps / 1e9` changes, so playing it presents at most 30 frames a
  second. Counting `frames_presented` or `editor-frame` events on that path can never reach 55
  and the item would fail on every device.
- **Decision:** `rust/sc-mobile/src/lab.rs` exports a `LabRender` object with its own render
  thread and its own `Compositor` (`Backend::Auto`). It opens the same native `Sink` on the
  `CAMetalLayer` that the editor uses and composites, every frame, an NV12 1280×720 screen layer
  generated for that frame (a bar sweeping once a second and a flashing top band) plus an RGBA
  square moved by an affine map, over a canvas-sized background, paced to at most 60 frames a
  second (the surface is Fifo, so a 60 Hz display paces it too). `set_active(false)` returns once
  the thread is parked; `detach` returns once the surface is dropped. The Lab measures five
  one-second windows (PASS when the slowest is at least 55 fps), then parks the renderer exactly
  as the resign-active path does, checks that no frame is presented for a second while parked
  and that frames resume after `set_active(true)`. The Lab screen forwards
  `willResignActive`/`didBecomeActive` to the renderer, keeps the pattern on screen after a
  single Render run so the owner can rotate the device and leave and return, and counts those
  cycles. The UI test backgrounds and foregrounds the app ten times and checks that the counter
  still advances.
- **Alternatives:** Playing the demo through the editor session (capped at 30 fps, see Evidence);
  lowering the threshold to the project's frame rate (C.2 forbids weakening a check); adding an
  `fps` argument to `debug_make_demo` (engine.rs belongs to another stream, and a 60 fps demo would
  measure decoding as much as presenting).
- **Consequences:** The Render item proves the compositor and the Metal surface at 60 fps and the
  park/resume gate; decoding speed is proven separately by the Decode item. The renderer uses a
  second GPU device while it runs; the Lab hides the pattern before the next item when running
  all items.

## ADR-031: Settings storage keys, resolution, and the generated licence list

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md D.8 "Settings" and M8.5.
- **Context:** D.8 lists recording defaults, storage per project and About with licences and a
  privacy policy, but not where the defaults live, which choices exist, or the licence file
  format. Desktop `engine/docs/LICENSES.md` §2.2 generates notices with cargo-about as a release
  artifact that is not checked in.
- **Evidence:** `CameraCaptureSource.Options` has `mode` (both, back, front), `microphone` and
  `fps`; frame sizes are fixed (1920×1080, front 1280×720 on the second rung of the two-camera
  ladder), so resolution is not a choice the capture stack offers. `format(for:size:fps:multiCam:)`
  accepts any frame rate the camera format supports. cargo-about 0.9.3 has a `json` template
  helper and `--frozen`. `engine/assets/fonts` has 13 OFL texts and one Apache-2.0 text
  (Special Elite). The sc-mobile graph for `aarch64-apple-ios` pulls in `uniffi`, `uniffi_core`,
  `uniffi_macros`, `uniffi_internal_macros`, `uniffi_meta` and `uniffi_pipeline`, all MPL-2.0.
- **Decision:** (1) Recording defaults are in `UserDefaults.standard`: `recording.mode` (String
  `both`/`back`/`front`, default `both`), `recording.microphone` (Bool, default true),
  `recording.fps` (Int 30 or 60, default 30); `RecordingDefaults.load()` turns them into
  `CameraCaptureSource.Options` for the Record screen, reading missing or unknown values as the
  defaults. Resolution is shown as "1080p HD", not stored. (2) Copy to Mac and Captions are rows
  saying "Coming in a later version" until M9 and M10. (3) Storage lists each project's `bytes`
  from the engine's `library` reply, largest first, a total, and
  `volumeAvailableCapacityForImportantUsage`. (4) `scripts/licenses.sh` writes
  `app/Resources/Licenses/licenses.json`, which is committed (the phone app has no CI release
  staging step to make it): cargo-about runs offline with `scripts/licenses/about.toml` (the
  rust/deny.toml allow list plus the six UniFFI crates under MPL-2.0) on sc-mobile for
  `aarch64-apple-ios`, and the font licences are added from `engine/assets/fonts`. Texts are
  stored once and indexed. The script fails if FFmpeg or gifski appears or UniFFI is missing.
  (5) The privacy policy is the desktop's, rewritten for the phone: no network, recordings stay
  on the device unless exported or copied, device backups include the app's documents.
- **Alternatives:** A JSON blob under one key (harder for the record stream to read); a
  resolution picker with one choice; generating the licence list at build time (cargo-about
  takes about a minute and the Xcode build does not run cargo).
- **Consequences:** `scripts/licenses.sh` must be re-run after an engine bump or any
  `rust/Cargo.lock` change; the Settings unit test checks the bundled file has the fonts and
  UniFFI and no FFmpeg or gifski. Native libraries compiled inside crates (Skia, FreeType,
  HarfBuzz) are not in the list, as on the desktop (LICENSES.md §2.4).

## ADR-032: The Swift fixture test maps each Rust fixture file by its exact name

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.4 and M1.3; replaces the key scheme
  of docs/adr-drafts/mirrors-fixture-names.md, which the Rust tests did not follow.
- **Context:** The Rust tests (`json_fixtures.rs`, `assemble_contract.rs`) write 96 fixtures under
  the names docs/FFI.md and docs/FFI_RECORDING.md list (`app-library-item.json`,
  `event-export-state-failed.json`, `roundtrip-editop-split.json`, `recording_begin_spec.json`).
  The earlier Swift table keyed fixtures by `<key>[.<variant>]` and by Rust type name, so 81 of
  them had no entry, and it still required the deleted `_placeholder.json`.
- **Evidence:** `ls rust/sc-mobile/tests/fixtures | wc -l` is 96; before this change the fixture
  suite reported 82 issues.
- **Decision:** `MirrorFixtureTests.table` maps every fixture file name (without `.json`) to one
  check: decode as a mirror type, decode as an event through `EngineEvent.decode` (an unknown
  event fails), `null` for actions that reply nothing, or a strict round trip (decode with unknown
  keys refused, encode, compare trees) for everything Swift sends back: `roundtrip-*`,
  `app-default-camera-key` and `editor-background-image` (both are later sent inside ops), and the
  recording specs (`recording_begin_spec`, `recording_begin_import_spec`,
  `recording_finish_result`, `add_tracks_spec`). A fixture with no entry fails, and an entry with
  no fixture fails, so the table and the folder stay equal. New mirrors for shapes that had none:
  `PosterReply {path}`, `EditorOpen {project_dir}`, `ProjectRenamed {from,to,title}`,
  `CaptionsAvailability {available}`; `editor-open` and `project-renamed` became typed
  `EngineEvent` cases. Two recording mirrors live in `app/Sources/Capture/RecordingJSON.swift`,
  which the Library stream does not own, and miss optional fields (`RecordingTrackSpec.device`,
  `AddTracksTrack.video`/`audio`). Their fixtures run under `withKnownIssue`, which fails the
  test as soon as the mirror is fixed, so the entry cannot outlive the gap.
- **Alternatives:** Prefix rules (`roundtrip-editop-*` → `EditOp`): shorter, but a new fixture
  would be checked by a guess instead of failing until someone chooses its mirror. Renaming the
  Rust fixtures to the old key scheme: churn in Rust and docs for no gain.
- **Consequences:** Adding a fixture in Rust means adding one line here in the same change. The
  check was proven once: removing `border` from `CameraKey`'s coding keys failed
  `roundtrip-camera-key`, `roundtrip-editop-set-camera-key` and
  `roundtrip-editop-set-camera-static`.

## ADR-033: App shell navigation, launch router and debug launch arguments

- **Status:** Proposed (2026-12-02). Fills in docs/PLAN.md D.3 (launch-argument router), D.8
  (Library row) and M1.4 where they are silent.
- **Context:** D.8 names the screens and how each is presented but not who owns the navigation
  state; the screens have fixed initializers (`LibraryScreen(app:)`, `RecordScreen(app:onDone:)`,
  …) written by six parallel streams. D.3 lists `-scScreen link`, but there is no Link screen
  before M9. M1.4's UI test must rename and delete the demo, and a UI test cannot uninstall the
  app between runs, so leftovers from earlier runs change what the Library shows.
- **Evidence:** app/Sources/App/{AppRouter,RootView,AppModel}.swift; app/UITests/LibraryUITests.swift;
  engine/app/src/core.rs `after_recording`.
- **Decision:**
  - One `@Observable AppRouter` on `AppModel` (`app.router`) holds the `NavigationStack` path
    (`.editor(projectDir:)`), at most one sheet (Import, Export, Settings, Lab) and at most one
    full-screen cover (Record, Add Yourself). Opening one presentation closes the other, because
    SwiftUI shows one at a time. Any screen can call `app.router.openEditor(dir)`,
    `present(.export(projectDir:))` and so on; `RootView` renders the state.
  - When Record, Import or Add Yourself finish with a project (`onDone(projectDir)`), the cover or
    sheet closes and the editor opens on that project, as the desktop does after a recording
    (`after_recording` in engine/app/src/core.rs opens the editor by default). `onDone(nil)`
    (cancelled, discarded) only closes it and returns to where the user was.
  - Sheets: Import and Export use the medium and large detents, Settings the large one; all three
    use `.presentationSizing(.form)` so they are form sheets on iPad. Lab (debug builds) uses the
    large detent.
  - `-scScreen link` opens Settings, where D.8 puts "Copy to Mac", until M9 adds its own screen.
    `-scScreen editor|export` open the newest project that is not still recording, after the demo
    is made when `-scDemo 1` is also given; with no project they stay on the Library.
  - `-scDemo 1` calls `debug_make_demo` with `{"title":"Demo"}` once, on the `EngineClient`
    actor, unless a project titled "Demo" already exists. The default demo has no camera track,
    so Add Yourself can be tried on it.
  - New debug-only argument `-scFresh 1`: deletes every `.sc` folder in the projects folder before
    the engine starts, so each UI test starts from an empty Library.
  - The startup error (`AppModel.startupError`) replaces the whole UI with a
    `ContentUnavailableView` that shows the engine's message.
  - `-scTextSize` is applied only when given; before, the app pinned every other launch to the
    `.large` text size, which ignored the user's Dynamic Type setting.
- **Alternatives:** Navigation state inside `RootView` with closures passed down (every fixed
  initializer would need new parameters); `NavigationSplitView` on iPad (D.8 keeps one stack and
  changes only the grid); deleting projects through the engine in UI tests (needs the app running
  first, and races the demo).
- **Consequences:** Other streams present screens through `app.router` rather than their own
  `.sheet` on the Library. `-scFresh 1` destroys data and exists only in debug builds.

## ADR-034: Library layout, posters and wording on the phone

- **Status:** Proposed (2026-12-02). Fills in docs/PLAN.md D.8 (Library) and D.6 (memory warning).
- **Context:** D.8 asks for a two-column grid on compact width with title, length, date and the
  badges "Recovered" and "On your Mac", a long-press menu and a delete confirmation. It is silent
  on the poster shape, what happens at accessibility text sizes, how "On your Mac" is known
  before M9, and the wording; the desktop Library (engine/ui/src/routes/Library.svelte) is the
  reference.
- **Evidence:** desktop `.poster { aspect-ratio: 16 / 10; object-fit: contain }`, `whenLabel`,
  `formatElapsed`, the "Recording"/"Recovered"/"Damaged" state labels and the "Move to Trash"
  dialog; docs/FFI.md (`library_trash` deletes for good, `poster` fails while inactive).
- **Decision:**
  - Grid: two flexible columns at compact width, one column at accessibility text sizes (two
    columns of 170 pt cannot hold a title at the largest size without clipping), adaptive columns
    of at least 220 pt (320 pt at accessibility sizes) at regular width. Posters are 16:10, the
    picture fitted on black, the length in a capsule in the corner, as on the desktop.
  - Badges sit under the title as capsules with a symbol and a word: "Recording", "Recovered",
    "Damaged" (the desktop's states) and "On your Mac". "On your Mac" reads an optional `on_mac`
    key of the library item; nothing writes it before M9, so it is hidden until then. M9 must
    emit the key under that name (or change this mirror field).
  - Dates use the desktop's "Today 10:00" / "Yesterday 10:00" / "Dec 1, 2026 10:00"; lengths use
    `formatElapsed` (`0:06`, `1:02:03`). VoiceOver reads "title, 6 seconds, date, badges".
  - Contrast and targets (checked by `performAccessibilityAudit`): the app's red accent is under
    4.5:1 on white for body text, so Import is an outlined capsule with primary-colour text
    beside the filled red Record button (white semibold title3 text, large text, 3:1), and the
    date line uses the label colour at 72 % rather than `.secondary`. Settings and Lab are
    framed 44 pt images in the toolbar; on iOS 26 the toolbar reports a 36 pt high content
    frame inside a 44 pt glass platter, so the UI test proves the 44 pt target by tapping 3 pt
    outside that frame.
  - Each card is a plain-style `Button` with the context menu, not a tap gesture: with a tap
    gesture the end of a long press could also open the editor under the menu.
  - Long-press menu: Edit, Export, Rename, Add Yourself, Delete. All but Delete's confirmation
    are disabled while a take is being written; Add Yourself is disabled when the project already
    has a camera track or is damaged (the `add_tracks` preconditions). The same actions are
    VoiceOver custom actions.
  - Rename: an alert with a text field ("Rename Recording"), trimmed, at most 100 characters (the
    desktop field's limit); an empty or unchanged name does nothing.
  - Delete: a confirmation dialog "Delete “title”?" with "Its recording and edits are deleted
    from this device. This can’t be undone. Videos you exported are kept." The phone has no
    Trash, so the desktop's "Move to Trash" wording would be untrue.
  - Posters: `app("poster")` gives the PNG path; Swift decodes it off the main actor
    (`preparingForDisplay`) and keeps it in an `NSCache` keyed by folder, `modified_s`, state and
    length. While the app is inactive the engine refuses to render, and the earlier
    `thumbs/poster-v1.png` is used if it exists. The cache empties on `.scDropImageCaches`.
  - The list reloads on `library-changed` and `project-renamed`, every time the screen appears
    (returning from the editor), on pull to refresh, and after each action.
- **Alternatives:** Badges over the poster (they cover the picture and clip at large sizes);
  square posters (most canvases are 16:9 or 9:16, and the desktop uses 16:10); an action sheet
  for rename (no text field).
- **Consequences:** M9 owns writing `on_mac`. Engine error text (`ScError.Message`) is shown as
  is; `EngineErrorText.of` unwraps it, because UniFFI's `errorDescription` is a debug dump.

## ADR-035: Scene lifecycle through UIKit notifications, audio session in one coordinator

- **Status:** Proposed (2026-12-02). Fills in docs/PLAN.md D.6 and trap 18.
- **Context:** D.6 requires `set_active(false)` to return before the scene finishes resigning
  active, `set_active(true)` + `audio_reset()` + a re-attach when it becomes active,
  `memory_warning()` plus dropping Swift caches on a memory warning, and `audio_reset()` after
  an interruption or route change; only Swift touches `AVAudioSession`, and the recorder needs
  `.playAndRecord` while recording.
- **Evidence:** SwiftUI's `scenePhase` changes arrive through a later view update, while
  `UIApplication.willResignActiveNotification` is posted synchronously on the main thread before
  the app resigns; the app declares one scene (`UIApplicationSupportsMultipleScenes` false).
  docs/FFI.md says `set_active` is main-thread safe.
- **Decision:** `AppLifecycle` (App/) observes the three UIApplication notifications with
  `queue: nil`, so `set_active(false)` runs synchronously inside will-resign-active. Became active:
  `set_active(true)`, `audio_reset()` (on the `EngineClient` actor), then
  `Notification.Name.scReattachPreview`, which preview owners use to re-attach or resize their
  `MetalLayerView`. Memory warning: `memory_warning()`, then `.scDropImageCaches`.
  `AudioSessionCoordinator.shared` (Common/) sets `.playback` / `.default` at launch without
  activating the session (opening the app never stops other audio), resets audio on interruption
  end, route changes (except category changes it made itself) and media-services reset, and
  offers `beginRecording()` (`.playAndRecord`, `.videoRecording`, speaker and Bluetooth A2DP) and
  `endRecording()` for the recorder and Add Yourself, plus `headphonesConnected`.
- **Alternatives:** `scenePhase` (asynchronous, too late for trap 16); each stream configuring
  `AVAudioSession` itself (the categories would fight).
- **Consequences:** The Record and Add Yourself streams call `beginRecording()`/`endRecording()`
  instead of setting the category. Background handling (finalize a take, pause export, stop the
  link) stays in those streams, which observe `didEnterBackgroundNotification` themselves.

## ADR-036: Pause, resume and stop read the clock inside the recorder's lock

- **Status:** Accepted (agent draft, layer 2 record stream; numbered by the integrator).
- **Context:** `RecorderTests.recordsWithAPauseAndFinishes` failed under machine load:
  `main.frames + main.dropped` was 63 where the test allowed at most
  `floor((stop − t0 − paused) / frameNs) + 1 = 62`.
- **Evidence:** two separate causes.
  1. *Code.* `Recorder.pause()`, `resume()` and the stop read `HostTime.nowNs()` before taking the
     lock that `captureVideo`/`captureAudio` hold while judging a sample. Under load the recorder
     queue could judge a frame presented after the press but before the pause was recorded: the
     frame was kept with `rec = h − t0` and the next frame after Resume got an earlier `rec`
     (the writer then counted it dropped), so one extra frame was counted at the pause edge.
     Resume had the mirror race (a frame after the resume dropped as "paused").
  2. *Test model.* The synthetic main frames sit on the grid `t0 + k × frameNs`, and the recorder
     keeps exactly the grid points in `[t0, pause start)` and `[pause end, stop)`. Each span
     rounds up on its own, so the correct count is between `floor(total)` and
     `floor(total) + 2`; the test's `± 1` around `floor` was wrong even with a perfect recorder
     (spans of 30.1 and 30.1 frames keep 31 + 31 = 62 frames, `floor(60.2) + 1 = 61`).
- **Decision:** pause, resume and stop now read the host clock while holding the lock. A sample
  judged before the press therefore has a presentation time before the press (samples are
  delivered after they are presented), so no sample crosses an edge. The test computes the exact
  number of grid points in each kept span (`RecorderTests.gridFramesKept`, itself unit-tested)
  and requires `frames + dropped` to equal it, with no tolerance.
- **Alternatives:** widening the tolerance to `+ 2` (hides the race); stamping the pause with the
  host time of the last judged frame (couples the clock to one track).
- **Consequences:** the pause edge is exact to the nanosecond of the press for every track; a
  regression shows up as a count mismatch, not a flake.

## ADR-037: How a crashed take reaches the Library, and how it is tested

- **Status:** Accepted (agent draft, layer 2 record stream; numbered by the integrator).
- **Context:** docs/PLAN.md M2.7: a take interrupted by a crash appears in the Library with
  "Recovered"; the check is a simulator test that kills the app mid-take and relaunches.
- **Evidence:** `assemble::begin` writes `project.json` in state `recording` before the first
  frame; `Engine::start` removes stale `.lock` files and runs `sc_record::recovery::scan`, which
  rewrites the state to `recovered`; `library` reports `state` from `project.json`, and docs/FFI.md
  says to badge "Recovered" when `state == "recovered"`. The phone's track files are fragmented
  QuickTime with one-second fragments, so a killed writer leaves every finished fragment
  readable. `RecordEngineTests.aTakeCutShortByACrashIsRecoveredAtTheNextLaunch` (real engine,
  writers never finished, a second `Engine` on the same folders) and the UI test
  `RecordFlowTests.testATakeCutShortByKillingTheAppIsRecovered` (`XCUIApplication.terminate()`
  mid-take, relaunch) both find the take `recovered`.
- **Decision:** no Rust change: the existing launch scan already marks the Library JSON. The
  Record screen does nothing at launch. The UI test reads the app's `project.json` from the
  simulator's container (the runner finds the app's container by its metadata plist), so it does
  not depend on the Library screen's accessibility identifiers.
- **Alternatives:** a debug launch argument that lists the Library on the Record screen (test
  code in the product); a Rust journal for recovery (not needed, G.1).
- **Consequences:** the "Recovered" badge itself is the Library screen's job; what this stream
  guarantees is that the item's `state` is `recovered`. Up to the last second of a crashed take
  (the unfinished fragment) is lost.

## ADR-038: Record screen behaviour the plan leaves open

- **Status:** Accepted (agent draft, layer 2 record stream; numbered by the integrator).
- **Context:** docs/PLAN.md D.6, D.8 (Record row) and M2.6 fix the Record screen's controls and
  the lifecycle rules, but not: what happens when the camera or microphone is refused, what the
  user sees after an automatic stop, how the preview and level meter get samples, who configures
  `AVAudioSession`, how the orientation lock reaches UIKit, and how the simulator records.
- **Evidence:** the desktop recording bar (`engine/ui/src/routes/Bar.svelte`) uses "Recording",
  "Paused", "Pause recording", "Resume recording", "Stop recording" and `formatElapsed`
  (`engine/ui/src/lib/format.ts`); its onboarding treats camera and microphone as separate,
  optional permissions. AVFoundation's capture session reconfigures the app audio session unless
  `automaticallyConfiguresApplicationAudioSession` is false. iPadOS ignores
  `requestGeometryUpdate` orientation masks for resizable windows. `UIApplication` asks the app
  delegate's `application(_:supportedInterfaceOrientationsFor:)` for the allowed orientations;
  a SwiftUI `App` has no delegate unless one is adapted. app/Tests/Record/RecordModelTests.swift
  and RecordEngineTests.swift exercise each rule below.
- **Decision:**
  1. **Permissions.** An explainer card comes before each system prompt (camera, then
     microphone). The camera is required: refusing shows "Camera access is off" with Open
     Settings (`UIApplication.openSettingsURLString`) and Close; "Not Now" on the camera
     explainer closes the screen. The microphone is optional: "Record Without Sound" or a refusal
     records without a `mic` track, the microphone toggle stays off and tapping it explains how
     to allow it in Settings.
  2. **Modes.** Both, Back, Front; Both only when `AVCaptureMultiCamSession.isMultiCamSupported`
     (the synthetic source always offers it). Mode and microphone are chosen before a take and
     fixed during it (each change builds a new capture source).
  3. **Refusals before a take.** Under 500 MB free (`Recorder.minimumFreeBytes`) Record shows
     "Not enough storage to record. At least 500 MB must be free; N is free now." and does not
     start; thermal `.critical` shows "Your device is too hot to record. Let it cool down, then
     try again.". During a take the recorder's own rules apply (ADR capture-recorder).
  4. **After the take.** A user stop, and a stop because the scene entered the background (inside
     a `UIApplication` background task), call `onDone(dir)` at once. An automatic stop
     (interruption, heat, storage) shows its message on a "Your take is saved" card with Open
     Recording, which then calls `onDone(dir)`, so the message is read before the editor opens.
     Close is hidden while a take runs; leaving the screen mid-take stops and saves it. A failure
     while saving leaves the take for the recovery scan and says so.
  5. **Preview and level.** Before a take, a `PreviewFeed` is the source's sink (synthetic frames
     to an `AVSampleBufferDisplayLayer`, microphone peaks to the meter); Record stops the source
     and the recorder starts it again with itself as sink and the feed as its tap
     (`Recorder.setTap`). Camera previews are `AVCaptureVideoPreviewLayer`s connected by
     `CameraCaptureSource.attachPreview` (explicit connections in a multi-cam session; the front
     preview mirrored) and rotated by an `AVCaptureDevice.RotationCoordinator` per layer. The
     other camera is a circular bubble dragged to the nearest corner, with a VoiceOver action
     "Move to next corner". The level meter is hidden from VoiceOver (an 8-point bar fails the
     44-point hit-area audit); VoiceOver reads the level in the microphone button's value
     ("On, level 40 percent"). The bubble keeps clear of the safe area and of the controls, whose
     heights are measured (they grow with the text size). The mode picker and the status pill
     use one layout (`RowOrColumn`) that is a row when it fits and a column otherwise, so their
     buttons keep their identity when the text size changes (`ViewThatFits` swaps whole
     subtrees, which the Dynamic Type accessibility audit reports as unsupported).
  6. **Audio session.** No app-wide audio session coordinator exists yet, so
     `Record/RecordAudioSession.swift` sets `.playAndRecord` with `.videoRecording` while the
     screen has the microphone on and restores the previous category on leaving. The capture
     sessions use the app's audio session and never configure it
     (`automaticallyConfiguresApplicationAudioSession = false`). With the synthetic source the
     audio session is left alone (no microphone prompt in the simulator).
  7. **Orientation lock.** `OrientationLock` locks to the current interface orientation when
     Record is pressed and unlocks when the take ends or fails. It asks the scene to re-read its
     orientations (`setNeedsUpdateOfSupportedInterfaceOrientations`,
     `requestGeometryUpdate`), and `OrientationLockAppDelegate` returns the lock from
     `application(_:supportedInterfaceOrientationsFor:)`; the app adopts it with
     `@UIApplicationDelegateAdaptor`. Where iPadOS ignores the request (resizable windows) the
     take is still upright, because the capture rotation is frozen while recording.
  8. **Simulator.** The simulator always uses `SyntheticCaptureSource` (device builds with the
     DEBUG argument `-scSyntheticCamera 1` too), sized for the interface orientation (288×512 or
     512×288, a 192×192 bubble) so the simulator's software HEVC encoder keeps up. DEBUG
     arguments `-scRecordStart 1` (start once ready) and `-scRecordPermissions explain|denied`
     (fake answers) make every state reachable for screenshots and UI tests.
  9. **Settings defaults.** The screen starts from the recording defaults Settings stores
     (`RecordingDefaults`, UserDefaults keys `recording.mode`, `recording.microphone`,
     `recording.fps`), read once when the screen opens. A saved Both on a device without
     multi-cam starts on Back. Microphone off in Settings means no microphone explainer or
     prompt until the user turns the microphone on here. The frame rate is used for every
     source (camera and synthetic) and is not changed on this screen. A camera or microphone
     choice made with the Record screen's own buttons is saved back as the new default, as the
     desktop's recording panel saves its choices (`engine/ui/src/routes/Panel.svelte`,
     `api.setSettings`); a microphone turned off by a refusal or by "Record Without Sound" is
     not a choice and is not saved.
- **Alternatives:** opening the editor straight after an automatic stop (the message would be
  lost); requiring the microphone (a refused microphone would block recording entirely); letting
  the capture session configure the audio session (it would override `.videoRecording` and fight
  the editor's playback session); locking orientation with a custom hosting controller (the
  screen is presented by SwiftUI, whose hosting controller is not ours to subclass).
- **Consequences:** the orientation lock only holds once `SimpleCaptureApp` adopts
  `OrientationLockAppDelegate`. When an app-wide audio session coordinator lands,
  `RecordAudioSession` should delegate to it. Camera preview, rotation and the microphone level
  on real hardware are ★ gate items (M2).

## ADR-039: sc-mobile is optimised in debug builds too

- **Status:** Accepted (2026-12-02). Extends docs/PLAN.md D.2 (`[profile.dev.package."*"]`).
- **Context:** The Lab's Export item on the owner's iPad (iPad8,1, iPadOS 26.7.2, debug build)
  wrote a correct 1080p30 file at 0.53× real time. The engine crates were already built at
  opt-level 3 by `[profile.dev.package."*"]`, but that does not cover workspace members, so the
  per-frame code in sc-mobile itself (I420 → NV12 interleave in `export_run.rs`) ran unoptimised.
- **Evidence:** Same device, same quick Export item: 0.53× before, 1.68× after (every other check
  unchanged and passing).
- **Decision:** `rust/Cargo.toml` adds `[profile.dev.package.sc-mobile] opt-level = 3`.
- **Alternatives:** Writing NV12 straight into locked pixel-buffer planes through an `extern "C"`
  function (the M0.10 fallback) — not needed while 1× is met with room to spare.
- **Consequences:** Debug builds of sc-mobile compile a little slower; device timings in debug
  builds now reflect release behaviour.

## ADR-040: A picked background picture is redrawn as an upright PNG or JPEG

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4.2 ("image chosen
  with the photo picker and stored through `background_image`").
- **Context:** `background_image` takes a PNG or JPEG path of at most 64 MB and copies it into
  the project's `assets/` (docs/FFI.md). The photo picker hands over HEIC, JPEGs that rely on an
  EXIF orientation, and 48-megapixel images; the Mac app must show the same picture.
- **Evidence:** `FrameEditsTests.pictureBecomesAnUprightJpegOrPng` (a rotated JPEG comes out
  upright with its sides swapped; TIFF becomes JPEG; alpha becomes PNG; 5000 px becomes 4096 px)
  and the engine test that stores one through `background_image` and sets it.
- **Decision:** `PhotosPicker(matching: .images)` loads the item as `Data`;
  `BackgroundImageFile.write` redraws it with ImageIO (orientation applied, long side at most
  4096 px) into the app's tmp folder as PNG when it has transparency, else JPEG at quality 0.9;
  the session stores it with `background_image`; the panel sets it with `set_canvas`; the temp
  file is deleted. No Photos permission is needed (the picker runs out of process).
- **Alternatives:** Passing the original file (HEIC fails in Rust; EXIF orientation may be
  ignored; huge files waste memory); a fixed JPEG for everything (loses transparency).
- **Consequences:** A background picture is at most 4096 px on its long side, more than any
  canvas short side (2160) needs.

## ADR-041: The camera bubble on a touch preview

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4.1 ("select it in
  the preview, drag to move, pinch to resize"), which does not say how the desktop's mouse
  gestures map to touch.
- **Context:** The desktop preview (engine/ui/src/routes/Editor.svelte `.cam`, `camDown`,
  `camMove`, `camWheel`) draws a dashed outline with four corner handles on the camera while
  paused; dragging the body moves it with `snapCenter` (12 CSS px), dragging a corner resizes it
  about its centre, the scroll wheel zooms the picture, and every drag edit goes out with the
  `cam-drag` coalescing key at most once per animation frame, sealed on pointer-up. Phones have
  no wheel and no hover, fingers are larger than handles, and the bubble can be 17 points wide on
  an iPhone preview.
- **Evidence:** geometry.ts and `stage::fit` are ported as `Geo` (app/Sources/Editor/Camera/
  GeoMath.swift) and pass the desktop's own tests and the shared Rust case table
  (app/Tests/Editor/GeometryTests.swift). The engine test `aDragIsOneUndoStep` shows twelve
  coalesced `set_camera_key` edits plus `seal` undo in one step.
- **Decision:** `CameraBubbleOverlay` sits over the preview (one `.overlay` line per layout in
  EditorScreen). It draws the outline where the engine drew the camera (`editor-frame` `camera`,
  divided by the layer scale), and while a finger moves it draws the dragged key locally (the
  `cameraRects` dst) so the outline follows the finger. Touch targets: 44-point squares centred
  on the corners; on a bubble smaller than 88 points the inside always moves it and the corners
  take touches just outside; the whole touch area is at least 44 points (120 when selected).
  Drag body = move with the desktop's snapping (12 points); drag corner = the desktop's corner
  maths; pinch = size × magnification, centre clamped inside; tap = select (a selected bubble has
  an accent outline and a larger pinch area; selection clears when playback starts or the timeline
  selection changes). Every gesture's edits go through `EditStream` with the `cam-drag` key
  (latest wins while one is in flight) and are sealed when the fingers lift. Camera zoom, which
  the desktop puts on the wheel, is the panel's Zoom slider. VoiceOver: the bubble is one element
  with an adjustable action (size ± 2 %) and four "Move to corner" actions.
- **Alternatives:** A full-preview gesture layer (would swallow touches meant for text and blur
  boxes from M5); pinch to zoom the camera picture instead of resizing (the plan says pinch
  resizes); sending every gesture change (floods the engine actor and the undo coalescer).
- **Consequences:** The overlay must stay the topmost camera layer when M5 adds text and blur
  overlays; it only takes touches inside the bubble's touch area. A two-finger pan is not
  supported (the desktop has none either).

## ADR-042: `-scDemo camera` makes the demo project with a camera track

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Extends the debug launch arguments of
  docs/PLAN.md D.3.
- **Context:** The camera bubble and its panel can only be UI-tested on a project with a camera.
  `debug_make_demo` already takes `camera: true` (rust/sc-mobile/tests/demo.rs), but the app
  always asked for a demo without one.
- **Decision:** `-scDemo camera` (debug builds) behaves like `-scDemo 1` and passes
  `camera: true` (LaunchArguments.demoCamera, AppModel.ensureDemo). `-scDemo 1` is unchanged.
- **Alternatives:** A separate argument (`-scDemoCamera 1`); a second demo title.
- **Consequences:** Without `-scFresh 1`, an existing "Demo" project is reused whatever it has.

## ADR-043: Panel edits go through one ordered stream, and slider drags seal on lift

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4 ("drags
  coalesce into one undo step") for SwiftUI sliders and gestures.
- **Context:** SwiftUI calls a slider's binding on every movement. `EditorModel.send` awaits the
  engine actor, so firing one `Task` per change can reorder edits and queue hundreds of requests.
  The desktop sends slider edits with a coalescing key (`cam-size`, `gain-<track>`, `focus-x`, …)
  and never seals them, so two separate drags of the same slider merge into one undo step there.
- **Evidence:** `EditStreamTests` (order, latest-wins per key, seal after what was queued, ops
  built at send time); the engine tests undo each control in one step.
- **Decision:** Each panel and the bubble overlay own an `EditStream`
  (app/Sources/Editor/Camera/EditStream.swift). Edits are sent one at a time in order; a waiting
  edit with the same coalescing key is replaced by the newer one; each op is built when it is
  sent, from the document as it is then (so a toggle after a slider drag keeps the new size).
  Slider drags (`EditSlider`) call `end()` when the finger lifts, which seals the run: each drag is
  its own undo step. The keys are the desktop's.
- **Alternatives:** One `Task` per change (unordered, floods the actor); debouncing (laggy
  preview); the desktop's never-sealed sliders (two drags would undo together).
- **Consequences:** VoiceOver slider adjustments (no editing end) still coalesce with each other
  until another edit; harmless.

## ADR-044: Link, unlink and slide live in the Camera panel

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4.1 ("unlink the
  camera track and slide its clips").
- **Context:** The desktop puts a chain button between the Screen and Camera lanes of its timeline
  (Timeline.svelte `onlink`) and slides an unlinked camera clip by dragging it. The phone timeline
  already slides unlinked clips by dragging (TimelineView, layer 2) but has no chain button, and
  the timeline belongs to another stream. A drag is also not reachable with VoiceOver or Switch
  Control.
- **Evidence:** Engine test `unlinkSlideAndLinkAgain`; UI test `testUnlinkSlideAndUndo`.
- **Decision:** The Camera panel has a "Follow the Screen" switch (`set_linked`, with the
  desktop's notices in the status line) and, while unlinked with one camera clip selected, four
  buttons that slide it by −1 s, −1 frame, +1 frame and +1 s (`slide_clip`; Rust stops it at its
  neighbours and at zero). Dragging on the timeline still works as before.
- **Alternatives:** A chain button on the timeline (the integrator may still add one; the panel
  switch does not conflict); timeline-only sliding (not accessible).
- **Consequences:** Frame-accurate sync fixes are possible without a drag.

## ADR-045: Text, blur boxes and Remove Silences on the phone and iPad

- **Status:** Accepted (layer 3, stream m5; provisional until ★ Gate M5).
- **Context:** docs/PLAN.md M5.1–M5.3 asks for the desktop's text tool, blur and black boxes and
  Remove Silences, "ported from engine/ui/src/lib/text.ts and the desktop text panel", but is
  silent on how a touch screen replaces the desktop's mouse gestures (double-click to type,
  pointer-captured handle drags, the screen eyedropper, the floating Remove Silences popover,
  keyboard-only text copy/paste) and on how the separate tool panels and the preview overlay
  share state.
- **Evidence:** engine/ui/src/routes/Editor.svelte (`addText`, `onTextMove`, `addBlur`,
  `blurMove`, `textChange`, the inline `<textarea>`), engine/ui/src/components/editor/
  TextInspector.svelte, SilencePanel.svelte and engine/ui/src/lib/text.ts, editor.ts; docs/FFI.md
  (`pick_color` is not on the phone; `silences` defaults `min_ms` 750 and `pad_ms` 150; the
  `editor-frame` event is in drawable pixels and quads are relative to the canvas).
- **Decision:**
  - The text model is a line-for-line Swift port (`Editor/Text/TextStyling.swift`): defaults,
    the ten presets, animation, easing and weight lists, `setFamily`, gradient, effects, box,
    `animDurations`, `snapAngle`, `snapPos`. Every change is a whole-item `upsert_text`, as on
    the desktop; slider and gesture drags use the desktop's coalescing keys and end with
    `seal`, so a drag is exactly one undo step.
  - Edits go through one ordered queue per editor (`LiveEdit`) that keeps only the newest value
    of a drag while one is in flight (the desktop throttles to one per animation frame), and
    panel controls build each change on the item last sent, so a quick second change never
    reverts the first.
  - Gestures: tap selects; drag moves (snapping to centre, thirds and 5 % margins with pink
    guides); pinch or a corner handle scales (0.2–6); twist or the round handle rotates
    (snapping at 0°, ±15°, ±90°, 180°); double-tap types on the text in place with a clear-ink
    field whose caret sits over the engine-drawn text (the desktop's transparent textarea), with
    a Done button above it. Handles are drawn small but take 44-point touches. VoiceOver gets
    named actions (type, move, larger, smaller, rotate) on each preview item.
  - The eyedropper is the system colour picker's own (it can sample the screen); the desktop's
    `pick_color` does not exist on the phone. Only bundled font families are offered (D.5); the
    app registers the bundled font files for its own process so presets and the inline field
    show the real faces.
  - Blur boxes: Add puts the desktop's default box at the playhead (key B on the desktop); Draw
    arms a one-shot drag on the preview to draw the box where it is needed ("draw on the
    preview" in M5.2). Draw is explicit so the drawing surface never sits over the camera
    bubble's gestures otherwise. A selected box shows the desktop's Blur / Black / Delete bar.
  - Remove Silences is a tool panel (sheet or inspector) rather than a popover. It behaves as
    the desktop's: re-asks `silences` 120 ms after the level, the shortest length or the
    document changes, starts at the suggested level, offers "Use the Suggested Level", shades
    the found ranges on the timeline through `EditorModel.marks` while open, and removes them
    with one `delete_ranges`. It adds the list of found ranges the plan asks for (tap one to
    move the playhead there). It sends `threshold_db` and `min_ms` only, as the desktop does, so
    the padding is the engine's default.
  - New text moves the playhead to where its in animation ends. The desktop leaves the playhead
    at the text's start, where the default Pop has drawn nothing yet, so there is no text on the
    preview to touch; on a touch screen the new text must be visible to be dragged or typed on.
  - Recent text styles live in UserDefaults (`sc.text.recent`, six newest) instead of the
    desktop's localStorage. New text uses the style of the last text change in this editor.
  - Text copy/paste with ⌘C/⌘V belongs to the keyboard-shortcut work of M8; the panel has
    Duplicate, Bring to Front, Send to Back and Delete.
- **Alternatives:** A UIKit overlay with gesture recognizers (more code, no gain for a handful
  of boxes); a permanent draw-on-preview mode for the blur tool (would steal drags from the
  camera bubble when the inspector switches tools); a separate colour picker with its own
  screen sampling (needs screen capture the app does not otherwise do).
- **Consequences:** The overlay is mounted on the preview by one modifier in EditorScreen (at
  both the compact and regular preview), and the compact tool sheet now takes the debug launch
  style (`.launchStyle(app.launch)`, as every other sheet does) so `-scTextSize xxxl`
  screenshots and audits reach the panels. Debug builds expose an `m5-state` accessibility
  element with the text, blur and mark state for UI tests.

## ADR-046: The privacy manifest declares four required-reason API categories, found in the linked binary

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

## ADR-047: The App Store build archives the device library only, and agents archive unsigned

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

## ADR-048: iOS store text lives in appstore/ios and is checked by a standard-library script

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

## ADR-049: What the full accessibility audit fails on, and Reduce Motion

- **Status:** Accepted (layer 3, stream m8; fills in M8.4).
- **Context:** M8.4 asks for a UI test that runs `performAccessibilityAudit()` on every screen.
  Run with every audit type, the audit also reports things the app does not draw or style:
  the user's video behind the editor and Record previews, the system's Liquid Glass bar buttons
  in sheet navigation bars, Form section footers and standard Picker/Toggle rows, and Apple's
  secondary label colour ("Contrast nearly passed": 3:1 but not 4.5:1 for small text). The
  editor's bars (top bar, tool strip, timeline controls) cap their text size and show the Large
  Content Viewer instead, which the audit reports as "Dynamic Type partially unsupported".
- **Evidence:** app/UITests/AccessibilityAuditUITests.swift prints every issue, excused or not
  (build logs `audit <screen>: …`). The audit found and this stream fixed: the editor's duration
  under the title (secondary on the bar; now primary and folded into the title button's
  accessibility value), the timeline summary, Snap, the tool strip's translucent bar (now opaque),
  the preview's blur-box bar (material over video; now an opaque capsule, chosen look filled),
  the Import sheet's descriptions (secondary on the card fill), the Record elapsed time and the
  Frame panel background summary ("may be clipped").
- **Decision:** One audit test per screen (Library, empty Library, Record ready, Export, Import,
  Settings, Add Yourself confirm) and one walking the editor and every tool panel, on iPhone
  (sheets) and iPad (inspector). Every issue fails except: the two previews; controls over the
  editor's picture for contrast; listed system-drawn elements (sheet bar buttons, two Form
  footers, three standard Settings rows and their picker values); unattributable issues (no
  identifier and no label); Dynamic Type in the bars that show the Large Content Viewer; and
  "Contrast nearly passed". Each exception is named in the test with its reason. Reduce Motion:
  the app's own animations (Record bubble snap, microphone meter, play/pause symbol change)
  go through `Motion`, which drops them when `accessibilityReduceMotion` is on; the timeline's
  fling already stops without deceleration. System sheet and navigation transitions follow the
  setting themselves; there are no auto-playing previews.
- **Alternatives:** Running only `.dynamicType`, `.hitRegion` and `.sufficientElementDescription`
  (what the M2/M5 tests did): misses contrast and clipping, which found real problems. Custom
  colours for every hint to beat 4.5:1: departs from the system look; Increase Contrast already
  raises it.
- **Consequences:** A new screen adds one audit test; a new exception needs a reason in the
  test. The M5 panel audit also accepts the capped bars, so it passes on iPad where the tool
  strip is beside the inspector.

## ADR-050: The iOS app icon is the desktop glyph redrawn full-bleed, with dark and tinted variants

- **Status:** Accepted (layer 3, stream m8; M8.6). Dark and tinted variants later dropped at the
  owner's request: one green icon for every appearance, as on the Mac (commit 648f690).
- **Context:** M8.6 asks for the icon from the desktop artwork (engine/app/icons/source.png).
  That artwork is a macOS icon: a rounded green square with a transparent margin and corners.
  iOS masks the icon itself and App Store Connect rejects icons with an alpha channel. iOS 18+
  also shows dark and tinted icons.
- **Evidence:** source.png is 1024×1024 RGBA; the rounded square spans pixels 100–924 with a
  diagonal green gradient (about #257A59 top left to #0D4B34 bottom right); the glyph (white
  brackets and S, red dot) has R = 255 throughout. The previous AppIcon-1024.png was a copy of
  source.png, alpha included.
- **Decision:** The square is scaled to fill the 1024 canvas; the gradient is fitted as a plane
  per channel over background pixels and the glyph is separated by its red channel
  (alpha = (R − bg)/(255 − bg)), then redrawn opaque on: the fitted gradient (any appearance),
  a near-black green gradient (dark), and black with the glyph in grey levels and the dot at 67%
  grey (tinted). All three are opaque 1024×1024 PNGs in AppIcon.appiconset with the standard
  `luminosity` appearances. The generator is a one-off CoreGraphics script (kept out of the repo;
  the method is above, so the icon can be regenerated if the desktop artwork changes). The
  launch screen stays `UILaunchScreen` with no keys: a plain system-background screen in light
  and dark, no logo. The display name stays `simple-capture` (`CFBundleDisplayName`).
- **Alternatives:** Cropping inside the rounded square (glyph about 60% of the icon, larger than
  the desktop's proportions); flattening the macOS icon onto a colour (iOS would mask an icon that
  already has its own rounded corners and margin).
- **Consequences:** The home-screen icon matches the Mac's glyph and colours without a
  double-rounded look. The integrator may move the generator into scripts/ if it should live in
  the repo (needs no new dependency: Swift and CoreGraphics only).

## ADR-051: Editor keyboard shortcuts are scene menu commands mirroring the desktop key handler

- **Status:** Accepted (layer 3, stream m8; replaces nothing in the plan, fills in M8.2 and the
  D.8 keyboard paragraph).
- **Context:** D.8 asks for the desktop editor's keys on an iPad keyboard (at least Space, J/K/L,
  arrows, Delete, ⌘Z, ⇧⌘Z, ⌘C, ⌘X, ⌘V, ⌘D, ⌘E, T and the split key), discoverable with the
  ⌘-hold list. SwiftUI offers `keyboardShortcut` on buttons in the view, `onKeyPress` (needs focus,
  not discoverable) and `Commands` on the scene (the iPadOS menu bar and the ⌘-hold list).
  Several keys (⌘Z, ⌘C, ⌘X, ⌘V, ⌘A) are also the system's text-editing keys.
- **Evidence:** engine/ui/src/routes/Editor.svelte `onkeydown` (the whole table, including ⇧←/⇧→
  one second, ↑/↓ previous/next cut, Home/End, N snapping, ⌘=/⌘- zoom, Esc clear, B blur box,
  ⌘A select all, and text-item ⌘C/⌘X/⌘V/⌘D); its `typing(e)` guard ignores keys while an input
  has focus. UIKit gives text input priority over plain-key commands
  (`UIKeyCommand.wantsPriorityOverSystemBehavior` defaults to false).
- **Decision:** One `EditorKey` table (app/Sources/Editor/EditorKeyboard.swift) lists every
  desktop key with its menu title; `EditorCommands` installs them on the `WindowGroup` as the
  Edit menu's Undo/Redo and Cut/Copy/Paste groups (replaced) plus "Playback" and "Timeline" menus.
  The open editor publishes an `EditorKeyTarget` with `focusedSceneValue`; it is nil while the
  Export sheet or the rename alert is up, so keys never act behind them. When a text field is
  first responder (found with a nil-targeted action) or there is no editor, ⌘Z/⇧⌘Z go to the
  responder's undo manager and ⌘X/⌘C/⌘V/⌘A are sent up the responder chain as the standard edit
  actions, exactly what the system menu would have done; the other editor keys do nothing while
  typing (as the desktop's `typing(e)`). J/K/L, frame steps, cut jumps, text paste and the Delete
  target are pure functions in `EditorKeys`, unit-tested against the desktop's rules. ⌘E moved
  from the Export button to the menu (one binding).
- **Alternatives:** `keyboardShortcut` on the visible toolbar buttons (only works while the
  button is on screen; Delete, Paste and Speed appear only with a selection, and the strip
  scrolls). Both of the following were built and measured in the simulator and dropped: a UIKit
  first-responder view with `keyCommands` (`wantsPriorityOverSystemBehavior`) and
  `pressesBegan`, and a focusable editor with `onKeyPress`. Either one makes something the first
  responder, and then the scene's replaced Cut/Copy/Paste commands stopped reaching the editor
  (⌘C did nothing); neither received an unmodified arrow, Delete, Esc, Home or End from XCUITest
  either (see Consequences).
- **Consequences:** XCUITest's `typeKey` does not deliver unmodified arrows, Delete, Esc, Home
  or End to the app at all (probed with a menu command, a first-responder `UIKeyCommand`,
  `pressesBegan` and `onKeyPress`: nothing arrived, while ⇧→ arrived through each). Those keys
  are covered by the unit tests of the key table and actions and by manual steps K2/K3 on a real
  keyboard; if on a device the system takes them before the menu, the fallback is the
  first-responder `UIKeyCommand` with priority for those keys only. Editor keys appear in the iPadOS menu bar under Edit, Playback and Timeline
  and in the ⌘-hold list. With no editor open, Cut/Copy/Paste/Select All/Undo behave as the
  system's. A future screen with its own ⌘ keys adds them to `EditorCommands` or its own
  `Commands`; the table in docs/MANUAL_TEST.md lists `EditorKey.allCases`.

## ADR-052: Editor layout rules for any window size

- **Status:** Accepted (layer 3, stream m8; fills in M8.1 and M8.3).
- **Context:** D.8 gives the regular-width editor an inspector column and a tall timeline
  with every lane, and the compact editor tool sheets "with a small detent so the preview stays
  visible". On an iPhone the 300-point detent covered the whole timeline (the Camera tool hid the
  camera lane it works on); on an iPad the inspector was a fixed 340 points and the tall
  timeline could take most of a short window at large text sizes.
- **Evidence:** Screenshots before the change (iPhone 18 Pro with the Camera sheet: lanes under
  the sheet; iPad Pro 11 editor) and after; desktop editor keeps the inspector at a fixed share
  of the window and the timeline at the bottom (engine/ui/src/routes/Editor.svelte).
- **Decision:** `EditorLayout` (EditorScreen.swift) holds three unit-tested rules.
  (1) Compact width with a tool sheet: the editor's column rises by the part of it the sheet
  covers, never more than at the sheet's smallest detent; the tool strip (which the sheet
  covers anyway) is left out meanwhile, so preview, transport and the timeline lanes of the
  tool stay visible above the sheet. It never rises by more than the preview can give up above
  its 120-point minimum (measured top bar, transport and timeline heights): at the largest text
  sizes the sheet then covers the lower lanes instead of pushing the top bar under the status
  bar, which the first version did. Not in a compact-height window (iPhone landscape), where
  nothing would be left. (2) The inspector is 34% of the editor's width within 320–440 points
  (45% within 360–560 at accessibility text sizes). (3) The tall all-lanes timeline is used
  when it needs at most 45% of the editor's height; otherwise the regular layout uses the
  compact lane set (the lanes of the selection and the open tool). The inspector header shows
  the tool's name as a heading and a "Tools" menu; the panel scrolls; there is no Done button.
  (4) A short window (vertical size class compact: any iPhone in landscape, including an
  iPhone Pro Max, which is regular width there) drops the timeline's zoom/snap row (pinch zooms;
  ⌘=, ⌘- and N from a keyboard) and lets the preview shrink to 60 points (compact) or the
  preview row to 112 points (regular), so the top bar, transport, timeline and strip all fit in
  about 400 points; before this the top bar was pushed off the screen (seen on iPhone 18 Pro
  Max landscape with the Text tool open). Tool sheets in a short window cover the editor, as
  the system presents them at full height there.
- **Alternatives:** A smaller detent (panels show too little); a vertical scroll view around
  the tall timeline (fights the timeline's own pan and drag gestures); switching on device type
  (D.8 forbids it).
- **Consequences:** `-scTool <tool>` (debug launch argument) opens a tool on launch for
  screenshots. UI tests close a tool with Done only when the sheet has one.

## ADR-053: How the phone's Captions panel drives SCSpeech

- **Status:** Accepted (2026-12-02, layer 3 stream m10). docs/PLAN.md M10.3, M10.4, G.7.
- **Context:** The panel must offer a language, "Download from Apple" when the model is missing,
  Generate with progress, Regenerate when the clips changed, and Remove; tests must never use a
  microphone, a model or the network. The desktop's `CaptionsPanel.svelte` does not exist yet.
- **Evidence:** `app/Tests/Captions/CaptionsModelTests.swift` (real engine, fake recognizer:
  generate, one-step undo, remove, edit keeps the key and restyles, regenerate from the cache,
  download only from the button, language default, the environment fake);
  `app/UITests/CaptionsUITests.swift` (the panel on the demo project with `SC_CAPTIONS_FAKE`).
- **Decision:**
  - `CaptionsModel` (in `app/Sources/Captions/`) holds the panel's state over a two-method
    `CaptionsEngine` protocol (`call`, `absorb`), which `EditorModel` already satisfies.
  - Generate: `captions_audio` → `Transcriber.transcribe` → `captions_apply`, with a step label
    ("Reading the sound…", "Recognizing speech on this device…", "Placing captions…");
    SpeechAnalyzer reports no fraction for a file, so only the download shows a percentage.
    Generate is always offered once the model is installed ("Generate Again" when captions
    exist; it replaces them). Regenerate appears only when `captions_status.regenerate` is
    true and uses the saved transcript, recognizing again only when none is saved for the
    language. `transcribe` never downloads; only the "Download from Apple" button calls
    `Transcriber.download`.
  - Language: the stored captions' language, else the device's, else one with the same
    language code, else `en-US`, else the first supported. The picker marks languages whose
    model is on the device.
  - Debug builds read `SC_CAPTIONS_FAKE` (a transcript path or the JSON itself) and
    `SC_CAPTIONS_FAKE_MODEL=missing` and use `FakeRecognizer`; release builds always use
    `Transcriber.system()`.
  - The local package `../engine/apple/SimpleCaptureKit` is added once in `project.yml`, with the
    `SCSpeech` product linked into the app target only. The unit-test bundle imports `SCSpeech`
    through its host app; linking the static product into the test bundle too would load two
    copies of its types.
- **Alternatives:** Running recognition inside the panel view (untestable); downloading the model
  when Generate is pressed (trap 32 forbids it); hiding Generate while captions exist (a user who
  picks another language could not caption again).
- **Consequences:** Another stream adds the same package for `SCLink`; the integrator keeps one
  `packages:` entry and adds that product next to `SCSpeech`.

## ADR-054: The phone's caption session actions, written before the desktop's

- **Status:** Accepted (2026-12-02, layer 3 stream m10). Implements docs/PLAN.md M10.1 and G.7;
  the plan says to port the desktop's `app/src/captions.rs` (D7.3), which does not exist yet.
- **Context:** The engine pin used for M10 carries `sc_core::captions` (D7.1: `Word`,
  `to_timeline`, `group`, `fingerprint`, `CaptionMarker`, `OutputCaptions`) and `SCSpeech` (D7.2),
  but no editor actions. The plan fixes what they do (G.7) but not their argument and reply
  shapes, nor the caption look beyond "a bottom-centre preset using the `words` in-animation".
- **Evidence:** `rust/sc-mobile/tests/captions.rs` (6 tests: status, no-sound, the WAV's format
  and timing, generate + one-step undo + edit keeps the key + remove, regenerate after a cut from
  the cache, save and reopen); `json_fixtures.rs` writes `editor-captions-*.json`; the app's
  `CaptionsModelTests` drive the same actions through the real engine.
- **Decision:**
  - Modelled on the desktop's `editor_silences` action: plain `call` actions on the editor
    session, no events (the phone runs recognition in Swift, so there is no helper to report
    progress). `captions_status {}`, `captions_audio {track?}`, `captions_apply
    {transcript, track?}` or `{locale, track?}`, `captions_remove {}`; shapes in docs/FFI.md.
  - The WAV covers the whole recording from recording time 0 (silence where the track has no
    samples, via `TrackAudio::open`), so transcript times are recording times with no offset.
    When a recording has several tracks of the chosen kind they are summed (segments never
    overlap); the marker names the kind, as `CaptionMarker.track` does.
  - `captions_apply` with a transcript caches it as `thumbs/transcript-v1-<track>-<locale>.json`
    and deletes the WAV; with only `locale` it reads the cache (Regenerate needs no recognizer).
    Locales are limited to letters, digits, `-` and `_` because they name a file.
  - Generate and Remove are each one `History::commit` of a document built by sequential
    `sc_core::edit::apply` calls (`DeleteText` of every item with the `caption` key, then one
    `UpsertText` per caption), with the history sealed before and after so the step never
    merges with a neighbour. `output.captions` is written with `OutputCaptions::new` on the
    document the captions were placed on.
  - Look: Inter 700 at 60 px (1080p), white, a 60 % black per-line box, centred at y = 0.86;
    in-animation `words`, linear, lasting until the last word's start × n/(n−1) (so word k of n
    appears near when it is said), clamped to 0.1 s … the caption's length; no out-animation.
  - `Engine::with_session` and `Engine::doc_changed` in `editor.rs` became `pub(crate)` so the
    new module can use them.
- **Alternatives:** A `captions_generate` action that runs recognition from Rust (impossible on
  the phone: SpeechAnalyzer is Swift-only); trimming the WAV to the track's first sample and
  adding an offset (one more number to get wrong across the boundary); one undo step per caption
  (G.7 forbids it); copying a desktop text preset unchanged (none of them is a caption look).
- **Consequences:** When the desktop's D7.3 lands, its action shapes should match these or the
  difference gets its own ADR and an engine bump. A WAV of a two-hour recording is about 230 MB
  in `thumbs/` until `captions_apply` deletes it (Swift also deletes it when recognition fails).

## ADR-055: No speech-recognition usage string until a device shows it is needed

- **Status:** Accepted, provisional until ★ Gate M10 (2026-12-02, layer 3 stream m10).
  docs/PLAN.md M10.2.
- **Context:** M10.2 asks whether iOS asks for speech-recognition permission when
  `SpeechAnalyzer` + `SpeechTranscriber` transcribe a file, and to add
  `NSSpeechRecognitionUsageDescription` only if it does. The simulator cannot run the real
  recognizer reliably, so the real answer comes from the owner's device.
- **Evidence:** The iOS 27.2 SDK's Speech headers mention authorization and the usage key only
  for `SFSpeechRecognizer` (`requestAuthorization`: "The prompt includes the custom message you
  specify in the `NSSpeechRecognitionUsageDescription` key"); the `SpeechAnalyzer` /
  `SpeechTranscriber` Swift interface has no authorization API or note. WWDC25 session 277's
  file-transcription example creates `SpeechTranscriber`, `SpeechAnalyzer` and calls
  `analyzeSequence(from: file)` with no authorization step; its only permission step is the
  microphone, for live audio. Apple's documentation pages could not be read as text from this
  machine, so this rests on the SDK and the session transcript.
- **Decision:** `app/project.yml` gets no `NSSpeechRecognitionUsageDescription`. The app never
  calls `SFSpeechRecognizer.requestAuthorization`.
- **Alternatives:** Adding the string anyway (harmless to App Review, but the plan says only if
  required, and it would make a later prompt look expected).
- **Consequences:** If the device shows a prompt or the app is terminated for a missing purpose
  string when Generate runs, add exactly "simple-capture turns the speech in your recording into
  captions on this device." under `NSSpeechRecognitionUsageDescription` in `app/project.yml`
  and record the result here (manual test CAP-2).

## ADR-056: Copy to Mac on the phone: provider, markers, listener and pairing details the plan leaves open

- **Status:** Accepted (2026-12-02, docs/PLAN.md M9.1-M9.4, G.5, D.6, D.8). Provisional until Gate D6;
  the engine pin used while building it is desktop `09054be` (branch `companion/d7-2-lib`, not yet on
  desktop main), so the integrator moves the real pin once desktop PRs #11, #14 and #15 merge.
- **Context:** G.5 fixes the wire protocol and `SimpleCaptureKit/SCLink` implements both ends
  (`LinkServer`, `ProjectProvider`, `LinkClient`). The plan leaves open how the phone builds the
  provider from the engine's Library, where "On your Mac" is stored, how `busy` is detected, where
  the paired Macs and the phone's `device_id` live, how pairing and the lifecycle drive the one
  listener, and how simulator tests reach the app's server.
- **Evidence:** `app/Tests/Link` (Swift Testing, simulator): provider file order and exclusions,
  persisted hash cache with change detection, states, poster JPEG, marker writes and stale-marker
  removal; Keychain attributes; an in-process `LinkClient` that pairs over 127.0.0.1 with a fixed
  secret, lists, pulls the real engine's demo project byte for byte, reports `done` (the Library's
  `on_mac` turns true), and receives `bye{background}` on resign-active. `app/UITests/LinkUITests`
  does the same through the real UI with `-scLinkLoopback`. Rust host test
  `library::tests::on_mac_follows_the_marker_and_is_left_out_when_false`.
- **Decision:**
  - **Provider (`app/Sources/Link/LibraryProjectProvider.swift`).** The list comes from the engine's
    `library` JSON (newest first), the project `id` from each folder's `project.json`, files straight
    from disk with `LinkPath.isSent`/`isValid` (no `.lock`, `thumbs/**`, dot paths or symbolic
    links), in `LinkPath.transferOrder`. `duration_ns` is the length the Library shows (edited
    length when there is one). `bytes` is the sum of the files that would be sent. `rev` in
    `list_ok` is given only when every file's hash is already cached ("null until hashed");
    `manifest` hashes what is missing.
  - **Hash cache.** `(path relative to the projects folder, size, mtime in ns)` → SHA-256, in
    `Application Support/simple-capture/link/hashes.json`. Relative paths survive the container
    move an app update causes. While Copy to Mac is on, every `library-changed` event (a take
    finalized, an import, an edit closing) triggers one background pass that hashes new files and
    prunes entries for files that are gone.
  - **States.** `recording` comes from the engine (`project.json` state). `busy` is a project open
    in the editor or Add Yourself (read from `AppRouter` through `ProjectActivity`, so the recorder
    and editor code are untouched) or any folder holding the engine's `.lock` (a take between
    begin and finish, `add_tracks`). `busy` and `recording` projects answer `not_ready`.
    Damaged and recovered projects are `ready`; the Mac's `import::land` decides.
  - **Poster.** The engine's `thumbs/poster-v1.png` (480 px wide; drawn on demand for ready
    projects) re-encoded with ImageIO as JPEG quality 0.8, scaled down if ever wider than 480 px,
    cached as `thumbs/poster-link.jpg` while newer than the PNG.
  - **"On your Mac".** `done` writes `.on-mac.json` (`{"v":1,"rev","at"}`) into the project folder.
    A dot file is never sent and moves with renames. Rust's `library` reports `on_mac: true` when it
    exists (left out when false, so the JSON fixtures are unchanged). Whenever the provider computes
    a project's `rev` and it differs from the marker's, it deletes the marker (the Mac's copy is
    older). After any marker change the service posts `library-changed` locally so the Library
    redraws. Nothing is ever deleted besides the marker.
  - **Keys and identity.** The link key: `LinkKeyStore`, Keychain generic password (service
    `com.simplecapture.link`, account `link-key`), `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`,
    not synchronizable, made with CryptoKit; Forget All Macs replaces it. The phone's `device_id` is
    16 random bytes in lowercase hex, made once and kept with the paired Macs' names and dates in
    `Application Support/simple-capture/link/peers.json` (no keys in it). `device_name` is
    `UIDevice.current.name` (the model name without the user-assigned-name entitlement, which is
    not requested), `model` is the hardware identifier.
  - **One listener (`LinkService`).** Runs only while Copy to Mac is on (a persisted switch, off by
    default) and the app is active; changes are serialized through one task queue. Pairing:
    scanning (VisionKit `DataScannerViewController`, QR only, codes that start with `SCPAIR1.`) or,
    in debug builds, pasting the code switches the listener to pairing mode for at most 120 s;
    `pair_done` saves the Mac (named as in the QR code) and the listener returns to normal mode.
    `willResignActive` and `didEnterBackground` say `bye{background}` (inside a UIKit background task
    so the frame leaves before suspension) and stop listening; `didBecomeActive` starts again.
    Resign-active is used, not only background, as the brief and M9.4 ask; Control Center therefore
    pauses a copy, and the Mac resumes it (G.5 landing step 6).
  - **Screen awake.** While a Mac is connected the idle timer is off; on disconnect it is turned back
    on only if Record, Add Yourself or Export (which manage it themselves) are not on screen.
  - **Status.** Ready / Waiting for <Mac> / Connected / Preparing “title” / Copying “title” /
    “title” is on your Mac / Paused / an error; a Local Network denial (`PolicyDenied`) says where
    to turn it on. Never a key or code.
  - **Screens.** Settings keeps a "Copy to Mac" row (Off / On / On, N Macs) that pushes
    `CopyToMacScreen`; `-scScreen link` presents the same screen as its own sheet (`AppRouter.Sheet.link`).
  - **Tests and debug.** `-scLinkLoopback <port>` (debug builds only) listens on 127.0.0.1 at that
    port without Bonjour, with a separate Keychain account, peers file and switch that start empty
    and off, so UI tests never touch a real pairing and never trigger the Local Network prompt.
  - **netcheck.** `import SCLink`/`SCLinkProtocol` join `Network` as imports allowed only under
    `app/Sources/Link/`; `NWBrowser`/`LinkBrowser` may not appear in `app/Tests` or `app/UITests`.
- **Alternatives:** Asking Rust for project ids and hashes (Rust would have to read every track and
  the plan keeps the link out of Rust); storing "On your Mac" in `project.json` (a shared-contract
  change and an autosave race with the editor); deriving `busy` only from `.lock` (the editor does
  not hold one on the phone); `kSecAttrAccessibleWhenUnlocked` (the listener only runs in the
  foreground anyway, but the plan names AfterFirstUnlockThisDeviceOnly); keeping the listener
  through resign-active and stopping only on background (fewer pauses, but not what D.6's M9.4
  test asks for).
- **Consequences:** The end-to-end pull is proven only against `LinkClient` over loopback; the Mac
  app (desktop D6) does not exist yet, so Bonjour discovery, the Local Network prompt, real Wi-Fi
  and USB, QR scanning with a camera and the "On your Mac" round trip with a real Mac are Gate D6
  items. The badge clears only when the provider next hashes the project (while Copy to Mac is
  on), so an edit made with Copy to Mac off keeps the badge until it is turned on again.

## ADR-057: GitHub CI runs a UI smoke set; the full UI suite is the local merge bar

- **Status:** Accepted (2026-12-03). Narrows docs/PLAN.md M0.5 ("CI runs `just check`").
- **Context:** GitHub's macos-26 image has Xcode 26.6 and the iOS 26.5 runtime only, on a 3-core
  runner. Run 47090000000-series (commit 2b18b3f): the simulator phase took over two hours and 12
  of about 70 UI tests failed with XCUITest snapshot timeouts ("Timed out while evaluating UI
  query") and 300-second waits running out, all of which pass locally (Xcode 27.2, iOS 27.2) on
  every run. The runner was also given an iPhone 11 simulator by `doctor`'s fallback.
- **Decision:** CI runs `just check-ci`: lint, cargo-deny, netcheck, Rust host tests, the
  simulator build, every unit test, and the UI smoke set (LaunchTests, LibraryUITests,
  SettingsUITests), then the engine-pin check. The full `just check` (all UI tests) stays the
  merge bar run locally before merging. `doctor` now prefers the newest iPhone Pro when the
  iPhone 18 Pro type is missing. The job timeout is 180 minutes.
- **Update (2026-12-03):** the first `check-ci` run (64d87ed) passed all 478 unit tests on iOS
  26.5; the one UI failure was the Library's Settings toolbar target check, which taps 3 pt
  outside the button's 36 pt accessibility frame and relies on the iOS 27 glass platter taking
  those touches. That check is now its own test, run by the local `just check` and skipped by
  `check-ci`; the iOS 26 target size is a manual device check (docs/STATUS.md).
- **Consequences:** CI proves the build on the oldest supported toolchain (Swift 6.2, iOS 26.5),
  all logic tests, and that the app launches and its first screens work; slow interaction tests
  are proven locally and on devices at ★ gates.

## ADR-058: Screen recording is the foundation: a broadcast upload extension and three sources

- **Status:** Accepted (2026-12-03). Replaces docs/PLAN.md D.1/D.7's "the phone records its
  cameras; screen recordings come in through Import" and the G.1 table's camera-only record
  rows; adds the `screen` row. Owner request (2026-12-03): "simple-capture is a screen recording
  app first and foremost … recording should be camera (front, back, or both), screen (screen,
  app, or selection, like the MacOS app), or both screen and camera (with choice of front or back
  camera)." The owner approved adding the App Groups capability to the shared App ID and chose
  "live camera where iOS allows it, otherwise recorded right after".
- **Context:** iOS lets an app record the whole screen, other apps included, only through a
  ReplayKit broadcast upload extension, started from the system broadcast sheet
  (`RPSystemBroadcastPickerView`) or Control Center. The extension runs in its own process with a
  memory limit of about 50 MB and hands files to the app only through an App Group container.
  While the user is in another app, iOS stops the app's camera, except on iPads where
  `AVCaptureSession.isMultitaskingCameraAccessSupported` (M1 and later) and the app keeps running
  in Picture in Picture; iPhone needs an entitlement Apple grants to video-call apps. iOS has no
  API to record one other app, so the Mac's "App" mode has no iOS counterpart.
- **Evidence:** Apple "Accessing the camera while multitasking on iPad"; developer forums
  threads 710193, 718817, 651367, 706972 (extension memory limit, App Group hand-off); the A12X
  iPad here reports multitasking camera access unsupported. Rust: `begin_fills_the_screen_row`,
  `begin_rejects_bad_screen_specs`, `every_case_loads_after_finish` (screen rows),
  `the_back_camera_bubble_is_not_mirrored`. Swift: `BroadcastImportTests` (the extension's
  `BroadcastTake` fed synthetic ReplayKit-like buffers, then imported by a real engine into a
  cropped `Region` project and a whole-screen `Display` project), `BroadcastGeometryTests`,
  `ScreenRecordUITests` (sources, Selection editor, camera choice, accessibility audit).
- **Decision:**
  - Target `SimpleCaptureBroadcast` (`com.simplecapture.desktop.broadcast`), App Group
    `group.com.simplecapture.desktop` on it and the app. The extension writes the screen, the
    microphone and the apps' sound with the recorder's own `TrackWriter` and one
    `RecordingClock` into `Broadcasts/<id>/` with `manifest.json`; it copies no frames (memory)
    and records ReplayKit's orientation. A Darwin notification and a slow poll tell the app.
  - The app imports a finished (or cut-off, then stale) recording with the import transcoder:
    upright, cropped to the selection, constant frame rate, BT.709; the sound files move in as
    they are. `recording_begin` gains the `screen` case with a `screen` spec
    (`Display { "ios:screen" }` or `Region { "ios:screen", method: crop }`) and optional
    `camera`, `mic`, `device_audio`; camera tracks and `add_tracks` gain `mirror` (the back
    camera is not mirrored). docs/FFI_RECORDING.md documents both.
  - The Record screen opens on Screen (remembered): Screen, Camera (the existing recorder) or
    Screen + Camera. Screen offers Entire Screen or Selection (a box over a picture of the
    screen, as on the Mac); Screen + Camera offers Front or Back. Record writes the request to the
    App Group and opens the system sheet. Settings has "Record" for the default source.
  - Screen + Camera: where iOS keeps the camera running (`LiveScreenCamera.isSupported`), the
    app records the camera during the broadcast, shown in Picture in Picture
    (`UIBackgroundModes: audio`, multitasking camera access), written in the recording's time
    from the extension's `t0`, and it becomes the `camera` track. Elsewhere, Add Yourself opens on
    the new project with the chosen camera right after the import.
- **Alternatives:** `RPScreenRecorder.startCapture` (records only simple-capture itself, useless
  for a screen recorder); cropping in the extension (memory: needs its own pixel pools); the VoIP
  background mode to run the camera on iPhone (App Review risk, the owner declined); keeping
  "Import a screen recording" as the only route (the owner's complaint).
- **Consequences:** The App ID now has App Groups, so the Mac App Store provisioning profile must
  be regenerated (`scripts/appstore-setup.sh`) and the CI secret updated before the next Mac
  store build (owner). The broadcast itself, the orientation mapping on a rotated device, the
  extension's memory on a large iPad screen, and the live camera on an M1 iPad are device checks
  (MANUAL_TEST "Screen recording"); none can run in the simulator.

## ADR-059: Copy to and from the Mac, for projects and exports (phone side)

- **Status:** Accepted (2026-12-03); phone side done at engine pin de561db (desktop ADR-074, PR
  #24), Mac side in desktop PR #25 (D6, ADR-075). Extends docs/PLAN.md D.7/D.8 "Copy to Mac" and
  G.5 (the Mac only pulls projects). Owner request (2026-12-03): "The copy to Mac functionality
  needs to work both ways export to Mac and import from Mac, and it needs to work for entire
  projects as well as exports."
- **Context:** G.5 is a shared contract (C.6): the message additions are made in the desktop
  repo's SimpleCaptureKit first (its own ADR, PR "Link: exports and push both ways"), then the
  engine pin moves. The phone needs a place for exports that are not in Photos or Files: ones made
  for the Mac and ones the Mac sends to post from the phone.
- **Evidence:** `ExportsFolderTests`, `ExportSheetModelTests.theMacDestinationKeepsTheExportUnderAFreeName`,
  `ExportsUITests` (with the accessibility audit).
- **Decision:** The device keeps exports in `Documents/Exports` (visible in the Files app;
  the Library's project scan ignores it because it is not a `.sc` folder). The Export sheet has a
  third destination, Mac, which moves the finished file there under a free name. The Library's
  Exports button lists them with Play, Share, Save to Photos and Delete. The link serves this
  folder to the Mac (`exports`, `get_export`) and receives into it and into the Library
  (`put_begin` … `put_commit`) once the desktop PR merges and the pin moves; a received project
  gets a fresh id when the Library already has one with that id, and is never merged.
- **Alternatives:** keeping every export (storage grows unseen); sending exports to the Mac from
  Photos (needs full Photos read access); a share-sheet AirDrop only (no projects, and no Mac
  → phone path inside the app).
- **Consequences:** Pushes are staged in `Documents/.sc-incoming/from-mac/` (same volume, so
  landing is a rename; the Library skips that folder). The phone receives only while Copy to Mac
  is on and the app is in front, like pulls. Real Wi-Fi, Bonjour and the Mac app's sheet are
  Gate D6 items (desktop MANUAL_TEST DL13–DL15, phone MANUAL_TEST below).

## ADR-060: Screen recording feedback: stop from the app, a picture of the screen, dimmed outside

- **Status:** Accepted (2026-12-03). Updates ADR-058 after the owner's iPad feedback.
  **Update (2026-12-03):** stopping from the app is withdrawn. On the iPad, iOS showed "Live
  Broadcast to simple-capture has stopped due to: …" and the owner prefers the system sheet for
  both start and stop; Stop opens the sheet again and the extension no longer listens for a stop
  notification. The rest of this ADR stands.
- **Context:** The owner asked that (1) the part of the screen outside a selection be greyed while
  recording, (2) the Home Screen be shown when choosing what to record, (3) Record and Stop not
  go through iOS's "Screen Broadcast" sheet, or the sheet say "Recording", and (4) the app get out
  of the way after Record. iOS gives apps no way to draw over other apps, no picture of the Home
  Screen or wallpaper, no way to start a system screen recording without the user's tap in the
  system sheet (whose wording apps cannot change), and no public way to send itself to the
  background. An extension can end its own broadcast (`finishBroadcastWithError`), and iOS then
  shows the message it passes. The owner chose "Stop directly with our message".
- **Evidence:** Apple developer forums threads 839450 and 118217 (no programmatic start), 131354
  and 102759 (`finishBroadcastWithError` from the extension; the message is shown);
  `ScreenRecordUITests` with the accessibility audit.
- **Decision:** Stop on the Record screen posts a Darwin notification; the extension finishes its
  files, then ends the broadcast with "Your recording is saved in simple-capture." If the recording
  is still running four seconds later (an extension from an older build), the system sheet opens
  as before. The Record screen's preview and the Selection editor draw a Home Screen in the
  device's shape (wallpaper, icons, dock) and grey out everything outside the selection; the
  footnote says the outline cannot be shown over other apps. Starting still needs the system
  sheet, and the app stays open after Start Broadcast.
- **Alternatives:** private API to stop silently or to suspend the app (App Review rejection); a
  frame of the last recording as the backdrop (shows whatever was on screen then, possibly private).
- **Consequences:** A forum report says ending broadcasts with `finishBroadcastWithError` can
  leave `replayd` holding memory; a device check (MANUAL_TEST "Screen recording" step 11) records
  ten stop-from-app recordings in a row.

## ADR-061: Your Devices: the phone copies with every paired iPhone, iPad and Mac

- **Status:** Accepted (2026-12-03). The phone side of desktop ADR-076 (PR #26); extends ADR-059.
  Owner request: "If a device is paired with a computer (or if 2 devices are paired or 2 computers
  are paired) via simple-capture, they should be able to transfer between each other." The owner
  chose Apple devices only for now.
- **Context:** Until now the phone only listened (a Mac connected to it). Phone↔phone needs the
  phone to connect too, and to pair by showing a code as well as by scanning one.
- **Evidence:** `DeviceLinksTests` (two devices over 127.0.0.1: A shows a typed code, B types it
  in lower case, both save each other with keys; A fetches B's project and video and sends a
  video; B connects back to A; a wrong typed code pairs nothing), `LinkServiceLoopbackTests`,
  `LinkUITests`, `SettingsUITests`, the accessibility audits.
- **Decision:** Copy to Mac becomes **Your Devices** (same switch and identifiers): "Show a Code"
  (the typed `XXXXX-XXXXX` code; this device then looks for listeners in pairing mode and pairs
  both ways with the one that accepts it) and "Enter a Code" (this device listens with that
  code). No QR codes (owner, 2026-12-03: QR is cumbersome between two Macs); the QR scanner is
  removed. A pasted SCPAIR1/SCPAIR2 text still parses (debug paste field, older Macs). A device paired both ways keeps its link key
  in the Keychain (`<account>-peer-<device id>`, AfterFirstUnlockThisDeviceOnly, not synced);
  `peers.json` stays key-free. Paired devices show Nearby or Not nearby (Bonjour, browsed only
  while the screen is open); opening a nearby one lists its projects and videos with Copy Here
  (projects land through `library_land`, videos in Exports) and a Send menu (a Library project or
  an Exports video). Forget All Devices also deletes the peer keys. The Info.plist Local Network
  text now says "between your own devices".
- **Alternatives:** keeping phones server-only (no phone↔phone); storing peer keys in
  `peers.json` (G.5 keeps keys out of files).
- **Consequences:** A Mac paired before ADR-076 is listed with "To open it from here, pair again"
  (it never handed its key over). Real Bonjour discovery and the Local Network prompt are device
  checks (MANUAL_TEST "Your Devices").

## ADR-062: Sending with AirDrop and the share sheet, alongside the paired link

- **Status:** Accepted (2026-12-03). Owner: "is the device pairing really necessary … Can't
  Apple's sharing basically handle it (like AirDrop)?"; asked to choose, the owner chose both:
  AirDrop and the share sheet for everyday sending, the paired link (typed code only) for
  browsing another device's projects and videos.
- **Context:** AirDrop between devices on the same Apple ID needs no pairing and no Local
  Network prompt, and works Mac↔Mac, phone↔phone and across; a video AirDropped to an iPhone
  goes straight to Photos. A project is a folder, so it must travel as one document.
- **Evidence:** `IncomingDocumentsTests` (an AirDropped project in `Documents/Inbox` lands once and
  the Inbox copy is removed; the same project opened again from Files is `already` and stays
  put; a video goes to Exports; other files are refused; Info.plist declares the type),
  `SendToDeviceUITests` (with the audit), `LibraryUITests`, `LinkUITests`, `ExportsUITests`.
- **Decision:** The app exports the UTI `com.simplecapture.project` (conforms to
  `com.apple.package` and `public.composite-content`, extension `sc`) and claims it as owner, plus
  MP4, QuickTime and GIF as an alternate viewer. A Library project's menu has **Share…** (the
  share sheet with the project package: AirDrop, Messages, Files…) and **Send to Device…** (a
  nearby paired device over the link). Exports rows have Share and Send to Device. Opening a
  `.sc` (AirDrop "Open in simple-capture", Files) copies it through `library_land` and opens the
  editor; opening a video copies it to Exports. Something arriving over the link shows a notice
  anywhere in the app, with Save to Photos for a video. The Mac app declares the same UTI and
  opens `.sc` packages (desktop follow-up PR).
- **Alternatives:** AirDrop only (no way to fetch from another device without walking to it);
  the link only (pairing for every pair of devices, the Local Network prompt, the Mac server
  entitlement).
- **Consequences:** Declaring the package type makes the Files app show each project as one
  item (opening it there opens simple-capture). Whether AirDrop between an iPhone and a Mac keeps
  a package intact is a device check (MANUAL_TEST "AirDrop").

## ADR-063: Review fixes: never interrupt, transfers that survive, effortless pairing, parity

- **Status:** Accepted (2026-12-03). From the owner's request for a general review (parity with
  the Mac, the phone augmenting the Mac, smooth device communication, an Apple-quality feel) and
  three read-only reviews (feature parity, device-transfer journeys, Apple integration).
- **Context:** The reviews found: a finished screen recording or an opened file closed whatever
  was on screen (an export in progress was cancelled); a running screen recording was invisible
  outside the Record screen; phone-started copies died when their sheet closed or the screen
  locked; Local Network denial showed as "Not nearby"; Mac-only wording on the phone; video
  copies duplicated as "name 2"; `.on-mac.json` travelled with AirDrop; only Forget All; no search
  or sort; no haptics or announcements; Exports rows were not buttons; a broken private-view
  lookup in the broadcast picker would have said "can't record".
- **Evidence:** `LibrarySortTests` (sorts, accent-insensitive search, Quick Action routing),
  `IncomingDocumentsTests`, `DeviceLinksTests`, `LinkUITests`, `SendToDeviceUITests`,
  `ExportsUITests`, `LibraryUITests`, `ScreenRecordUITests`, the accessibility audits; 506 unit
  tests pass.
- **Decision:**
  - Navigation: `AppRouter.arrive` opens a finished recording or opened project only when the
    user is not busy (a sheet, Add Yourself, or another project in the editor); otherwise an
    "… is saved · Open / Later" notice. The Library shows a running screen recording (time,
    Stop…), its saving progress and failures.
  - Transfers: sessions belong to `DeviceLinks`, outlive their screen, keep the screen awake and
    hold a background task while copying, show an app-wide progress notice with Cancel; browsing
    is reference-counted and only runs with copying on; Local Network denial shows a row with Open
    Settings; video copies dedupe by content everywhere; markers about the sender's copy are
    stripped from opened projects; Forget one device (swipe or menu); the typing side says "Paired
    with …"; status names the connected device.
  - Pairing without typing: Show a Code also offers "Send Code with AirDrop…" (a `.scpair` file,
    UTI `com.simplecapture.pairing`; opening it starts pairing); Enter a Code is a sheet with a
    Paste button (Universal Clipboard).
  - One place to send: Send to Device lists nearby paired devices and, below, the share sheet
    (AirDrop, Messages…); a finished export kept in Exports offers Share… at once.
  - Library: search and the Mac's sorts (newest, oldest, longest, largest, name); a Your Devices
    toolbar button; "Rename Project" everywhere; tapping a take still being saved says so.
  - Feel: success/error/start/stop haptics and VoiceOver announcements for recording, export and
    import; Exports rows are buttons opening Quick Look (videos and GIFs); Home Screen Quick
    Actions (Record Screen, Record Camera, Import, Your Devices) through a scene delegate; the
    system broadcast button is shown if it can't be pressed for the user; wording says "no
    internet" and "Exports (for your devices)" instead of Mac-only phrases.
  - Parity with the Mac: Import › From Files (any video becomes a project, the Mac's "plain
    video" path), Exports › Edit as New Project (a video sent from the Mac becomes a project),
    Export › Include Sound off (MP4/MOV without audio; `check_format` and the sheet whitelist now
    allow it), and a countdown before camera takes (Settings › Countdown: Off, 3, 5, 10 s; Record
    again cancels it). Screen recordings keep iOS's own 3-second countdown.
  - Spotlight: Library projects are indexed on the device (title, date, length, poster) and a
    result opens the editor. iPad drag and drop: drop a video on the Library (it becomes a
    project) or a `.sc` project (it is added); drag a project card out as its package and an
    Exports row out as the video.
  - "Screen recording saved · Tap to edit it": the broadcast extension posts a local
    notification when a recording finishes (useful when it was stopped from the status bar or
    Control Center while in another app); iOS asks for notification permission once, the first
    time Record is tapped. No entitlement.
- **Alternatives:** keeping per-screen sessions (copies lost on Back); a QR for pairing (owner
  declined).
- **Consequences:** Widgets, Live Activities, Control Center controls, App Intents/Shortcuts, a
  Share extension and Handoff are D.7 non-goals or need entitlements: listed for the owner in
  docs/STATUS.md "Questions for the owner".

## ADR-064: Record control, Live Activities and Handoff

- **Status:** Accepted (2026-12-03). Owner (answering STATUS question 7): no Shortcuts or Siri,
  no Photos share entry; yes to "a Control Center and/or Action button entry for record (and
  … for stop)", "a Dynamic Island timer while recording and copying between devices", and
  "continue on Mac". Replaces D.7's "widgets, Live Activities … do not build" for these three.
- **Context:** iOS starts and stops a system screen recording only from its own sheet, so a
  control cannot record by itself; it can open simple-capture with the sheet already up. Live
  Activities start only from the app in front. Handoff needs the same Team ID on both apps and
  an activity type in NSUserActivityTypes; no entitlement.
- **Evidence:** `ControlRequestsTests`, `HandoffTests`; the signed device build registers the new
  extension.
- **Decision:**
  - New target `SimpleCaptureWidgets` (`com.simplecapture.desktop.widgets`, App Group
    `group.com.simplecapture.desktop` to read whether a recording runs): a `ControlWidget`
    "Record Screen" (shows "Stop Recording" while a recording runs; available in Control Center,
    the Lock Screen and on the Action button) whose `OpenRecordIntent` (not discoverable, so not
    in Shortcuts) opens Record and brings up the system sheet — Start Broadcast, or Stop
    Broadcast while recording. The same happens for `simplecapture://record`.
  - A Live Activity (`NSSupportsLiveActivities`): while a screen recording runs, a red dot and
    the running time in the Dynamic Island with Stop (opens the sheet); the extension turns it
    into "Screen recording saved" when the recording ends (and the app ends it when it next comes
    to the front). While a copy runs between devices, its title and progress.
  - Handoff: the editor advertises `com.simplecapture.project` with `project_id`, `folder`,
    `title`, `device_id` and `device_name`; continuing opens the local project with that id, or
    copies it from the advertising device when it is paired both ways (turning copying on and
    browsing for up to ten seconds), or says "Pair <device> in Your Devices to continue its
    projects here." The Mac implements the same contract (desktop Handoff ADR).
- **Alternatives:** a toggle control that starts the broadcast (impossible); App Shortcuts (owner
  declined).
- **Consequences:** The widget extension is a new App ID with the App Group (automatic signing
  registers it); the Mac App Store profile regeneration noted in ADR-058 covers the group.
  Control, Dynamic Island and Handoff are device checks (MANUAL_TEST "Control, Dynamic Island,
  Handoff").

## ADR-065: Camera takes on the phone

- **Status:** Accepted (2026-12-03). The phone side of desktop ADR-080 (PR #31). Owner: "you
  should be able to record additional selfie/camera recordings in the edit screen … If there is
  no selfie recording, you should be able to add one. If there already is one, you should be able
  to add multiple more … 100% possible on both MacOS and iOS."
- **Context:** The engine (ADR-080) models each later camera recording as a take with its own
  clock, placed on the camera lane by `add_camera_take`, with its microphone heard only under its
  clips; edits on the camera lane work on take clips. The phone had only Add Yourself (one camera,
  refused when a camera exists).
- **Evidence:** `camera_takes_are_added_in_the_editor` (two takes under fresh ids, on the lane,
  saved; one undo removes the second), `MirrorFixtureTests` (`add_camera_take`, `Clip.source`,
  `Track.take` round-trip), `EditorM4UITests.testRecordingCameraTakesInTheEditor` (two takes
  recorded with the simulator's synthetic camera land as `camera-2` and `camera-3`); 516 unit
  tests pass.
- **Decision:** Camera panel › "Record Yourself" (no camera yet) or "Record Another Camera Take"
  opens a short sheet over the editor (its preview stays in view): Front or Back, "Play the
  video's sound" (on when headphones are connected), Record. After a 3-2-1 countdown the timeline
  plays from the playhead (muted unless asked, via the new `set_muted` editor action) while the
  camera and microphone record with the Add Yourself recorder (`t0` = the host time playback
  started, so file time 0 is that moment); Stop, or the end of the timeline, finishes the files
  and `add_take` puts the take at the playhead as one undo step (Rust: `assemble::new_take`
  probes the files like `add_tracks`, then the Mac's `finish_take` steps). The camera controls
  edit the overlay of the camera showing at the playhead (`editor-frame.camera_overlay`, now
  emitted by the phone too), so each take is placed on its own; the camera lane draws take clips
  in indigo with a "Take N" badge (and VoiceOver says it). The Rust port follows the engine API
  changes (`Limits::of`, `&Limits`, `Track.take`, `Clip.source`).
- **Alternatives:** recording while the raw clip plays (Add Yourself's way): wrong once the
  timeline is edited.
- **Consequences:** Take thumbnails and waveforms (`k-<take>…`, `peaks-take-…`) are not yet
  drawn on the phone's camera lane (take clips show a solid colour); Add Yourself in the Library
  stays for projects without a camera. Live camera capture is a device check (MANUAL_TEST "Camera
  takes").

## ADR-066: Parity and device-link review fixes

- **Status:** Accepted (2026-12-04). Replaces docs/PLAN.md M9.2's "`busy` while that project is
  open in the editor" and changes the D.6 listener trigger from "will resign active" to "entered
  background" (the D.6 table's own wording).
- **Context:** The owner asked for a full analysis of parity between the Mac and the phone, the
  phone as a value-add, and smooth device-to-device communication. Read-only reviews of both
  repos (iOS 4050c0e, desktop 8343675) found bugs and drift; this ADR covers the phone-side fixes
  that need no owner decision. Mac-side fixes go through desktop PRs (link reliability, undo
  steps, shared landing).
- **Evidence:** `camera_takes_are_added_in_the_editor` now waits for `take_thumbs` and the
  take's `peaks-take-…` file; `a_camera_take_microphone_is_not_the_recording_sound`;
  `EditorTimelineMappingTests` (take thumbnails, take waveform, never the recording's mic under a
  take); `LinkServiceLoopbackTests` (inactive keeps serving, background says bye after the grace);
  `onlyAddYourselfMakesAProjectBusy`; `HandoffTests` (own id beats a copy, newest folder);
  `ReceivedNoticeTests`, `IncomingCleanupTests`, `ScreenAwakeTests`, `LinkErrorWordingTests`,
  `discardAndRestartThrowTheTakeAway`, `EditorKeyboardUITests.testCommandLGoesToTheLibrary`.
- **Decision:**
  - Camera takes (desktop ADR-080 parity): the main waveform and captions skip take tracks; each
    take gets its own thumbnails (`k-<take>-…`, `take_thumbs` event) and waveform
    (`peaks-take-<take>-v1.bin`), drawn on its clips; the camera thumbnails follow
    `main_camera_track` as on the Mac.
  - Link lifecycle: the listener stops only when the app enters the background, and a connected
    device gets up to 25 s (in a background task) to finish before `bye{background}`. Control
    Center, banners and alerts no longer cut a copy.
  - A project open in the editor is served as `ready`, as the Mac does (its editor saves
    atomically; the `rev`/`changed` check catches a project that changes mid-copy). Add
    Yourself still makes its project `busy`. This lets Handoff copy what the phone is editing.
  - Handoff matching follows the Mac's `find_local`: the project itself before a copy made from
    it, then the advertised folder, then the newest folder name.
  - Opening a `.scpair` file asks "Pair with “name”?" first: anyone nearby can AirDrop a file.
  - The "arrived" notice is kept by the app until dismissed, not read from the link's status.
  - Send to Device restarts browsing when sharing is turned on there; showing a code retries a
    device that reappears and stops browsing when it ends.
  - The screen-awake flag is held per reason (`ScreenAwake`), so a finished copy can't let the
    screen sleep mid-export or mid-recording.
  - Unfinished copies in `.sc-incoming` are removed after 7 days untouched; the folder is
    excluded from iCloud Backup.
  - Link errors are worded for people (what happened, what to do), never the system's
    "SCLink.LinkClientError" text.
  - Harmonized with the Mac: 3-second countdown by default; "Let Other Devices Copy with This
    iPhone/iPad" and "Your Devices" wording; Restart and Discard during a camera take, asked
    first with the Mac's questions; ⌘L opens the Library; an already-present project that is
    opened again opens instead of only saying so.
- **Alternatives:** keeping the editor's project `busy` and making Handoff wait (the user would
  have to leave the editor on the phone to continue on the Mac); stopping the listener on resign
  active with a shorter restart (every pull-down of Control Center would still drop a copy).
- **Consequences:** A copy can now run while the project is being edited; if an edit lands
  mid-copy, the copy fails with "changed" and trying again takes the new version. The UI tests
  that record pass `-recording.countdown 0`. Owner decisions from the same review (phone as Mac
  remote, phone as mic or second camera, send-back replacing the original, rev-aware Handoff,
  continued-processing copies, automatic sending) are listed in STATUS "Questions for the owner".

## ADR-067: Recently Deleted

- **Status:** Accepted (2026-12-04). The plan is silent (D.8 Library says only "delete, with a
  confirmation"); this follows the Mac, which moves a deleted project to the Trash.
- **Context:** The parity review found deleting on the phone permanent (`remove_dir_all`) while
  the Mac's Delete can be undone from the Trash. iOS has no Trash for an app's Documents, and
  Apple's own apps (Photos, Notes, Files) keep deleted items for 30 days in Recently Deleted.
- **Evidence:** `recently_deleted::tests` (delete, restore under a free name, 30-day purge,
  names stay inside the folder), `library_lists_renames_and_trashes` (the actions end to end),
  `RecentlyDeletedTests`, `LibraryUITests.testDemoAppearsThenRenameAndDelete` (delete, then
  restore from Recently Deleted).
- **Decision:** `library_trash` moves the project into `<projects>/.recently-deleted/` with a
  `.deleted-at` stamp. The dot folder keeps it out of the Library, the device link, Spotlight
  and the Files app. New actions `library_deleted`, `library_restore` and `library_purge`;
  anything deleted more than 30 days ago is removed at launch and when the list is read. The
  Library ends with a "Recently Deleted" row when something is there; its screen restores
  (swipe or menu), deletes now, or deletes all, each permanent step asked first. The delete
  confirmation now says the project moves to Recently Deleted for 30 days.
- **Alternatives:** an Undo banner after delete (gone once dismissed; no help a day later);
  `FileManager.trashItem` (not available for an iOS app's container).
- **Consequences:** Deleting no longer frees space at once; Settings › Storage still counts
  only the Library, and Delete All in Recently Deleted frees it. A project restored while a
  project now has its folder name gets " 2".

## ADR-068: Recording markers in the phone's editor

- **Status:** Accepted (2026-12-04). Follows desktop ADR-085 (markers in recordings, the remote).
- **Context:** The Mac now records markers (the Mark hotkey, and soon the phone as a remote) as
  an optional `recording.markers` list, and its editor shows them as flags on the ruler with `;`
  and `'` to jump. A project copied to the phone must show the same markers.
- **Evidence:** `markers_show_where_they_are_on_the_timeline` (state carries them on the edited
  timeline; a cut-out marker disappears after an edit), regenerated JSON fixtures with `markers`,
  `EditorKeyboardTests` (`;` and `'` bound; `markerJump` rules), 527 unit tests pass.
- **Decision:** the phone's `editor_state` and every doc update carry `markers` from
  `sc_core::edit::markers_on_timeline`, as the Mac's do. The timeline draws a yellow flag on the
  ruler at each; `;` and `'` (Playback menu: Previous Marker, Next Marker) jump more than half a
  frame from the playhead, as the Mac's `markerJump`; VoiceOver's playhead has Previous Marker
  and Next Marker actions. Markers are not edited on the phone (as on the Mac in v1).
- **Alternatives:** none worth keeping; the Mac's shape is the contract.
- **Consequences:** Phone recordings have no markers until the phone can place them (Feature 2
  sessions and the remote add them on the Mac's recording).

## ADR-069: The phone as a remote for the Mac's recorder

- **Status:** Accepted (2026-12-04). The owner chose this feature from the value-add review
  (STATUS question 9a). Follows desktop ADR-085 (protocol feature `remote`).
- **Context:** The Mac's recorder can be driven by a paired device over the link: `remote_state`
  (long poll), `remote_action` (record, stop, pause, resume, camera, mark, switch, with `expect`
  so a double tap can't toggle twice) and `remote_sources`. The Mac offers it in
  `hello_ok.features`.
- **Evidence:** `RemoteModelTests` (record, pause, mark with a trimmed label and stop reach the
  Mac with the phase the phone saw; a change made on the Mac is shown instead of toggling;
  offline and refused say what to do and recover; the notes file name stays inside its
  folder); 532 unit tests pass. The Mac side and the device check are desktop ADR-085's.
- **Decision:** Your Devices › a Mac shows a Remote button when the Mac offers `remote`. The
  Remote screen has Control (status and a ticking timer, a large Record/Stop, Pause/Resume,
  Mark (touch and hold for a label), Show/Hide Camera, Switch Source with "Pick on Mac") and
  Notes (large text kept on this device per Mac, never sent). It uses two bare connections (one
  waits for state, one sends actions), retries every 3 s when the Mac can't be reached, and
  keeps the screen awake while open.
- **Alternatives:** a Lock Screen Live Activity with buttons (needs push updates, so internet);
  driving the Mac through Handoff or Shortcuts (declined, ADR-064).
- **Consequences:** The remote works while simple-capture is in front on the phone. Remote and
  the copy session to the same Mac are separate connections (the Mac serves up to four,
  desktop ADR-082).

## ADR-070: The phone's capture engine for a Mac recording

- **Status:** Accepted (2026-12-04). First iOS part (I3) of desktop ADR-086 (the phone as a
  synced microphone and/or camera for a Mac recording); the link, the waiting screen and the
  device gate come with I4 and I5.
- **Context:** The Mac records one camera and one microphone; the phone can now be either. Its
  files are merged into the Mac's recording as ordinary tracks, so they must be stamped in the
  Mac's recording time: Mac host time minus the Mac's start, with the Mac's pauses left in as
  gaps (the Mac's EDL cuts them), and with the drift between the two clocks corrected while
  writing (audio is placed by sample count). The phone's own takes (G.3) remove pauses and start
  at the first main frame, so they cannot be reused as they are.
- **Evidence:** `LinkedTimebaseTests` (first model taken as is, the `ClockFit::mac_of_phone`
  inverse, no jump at an update, 100 ppm and 200 ppm slews meeting the target after 10 s and
  250 s, a pending meeting point replaced, slopes within 200 ppm of their model, 40 random
  updates continuous and increasing, a skew over 200 ppm refused), `LinkedRecordingClockTests`
  (nothing kept before the sync or the start, pauses as gaps, late pause and resume, replayed
  commands, first stop wins, elapsed time), `RecorderLinkedTests` (a microphone-only capture
  keeps recording when the app goes to the background and keeps its pause in the file; a camera
  capture ends as `interrupted:locked`; a microphone interruption ends with its reason; a take
  the Mac never started is discarded; a local recorder ignores linked commands),
  `CaptureFolderBackendTests` (the desktop golden `capture_v1.json` decodes strictly to the
  contract value and round-trips; unknown keys survive; the backend writes the golden shape);
  562 unit tests pass.
- **Decision:**
  - `LinkedTimebase` holds `L`, the phone-to-Mac mapping, as the segments `capture.json`
    `applied` lists: the first `cap_sync` model is taken as is; each later one keeps `L`
    continuous and slews at `1/(1+s′) + clamp(error / 10 s, ±200 ppm)` until it meets the model,
    with the meeting point logged as its own segment (dropped if a newer update comes first).
    Until the Mac's start is known no sample has been stamped, so `LinkedRecordingClock.sync`
    moves `L` to the new model at once (spec §5 says only "start with `L = T`").
  - `LinkedRecordingClock`: `rec = L(h) − S`; a sample is dropped before `S`, inside a Mac pause
    `[a, b)` or at or after the stop; pauses are not subtracted. Start keeps its first instant,
    a pause or resume already heard is ignored, the first stop wins, so the Mac can replay its
    log after a reconnect. `elapsedNs` leaves pauses out, like the Mac's timer.
  - `Recorder` takes a `Timebase` (`local`, today's behaviour and the default, or `linked`). A
    linked recorder needs no main video track; `start()` arms it (the source runs, nothing is
    written) and `sync`, `start(atMac:)`, `pause(atMac:)`, `resume(atMac:)` and
    `stop(atMac:ended:)` follow the Mac. Going to the background does not stop a capture with no
    video; with video it ends as `interrupted:locked`. Other interruptions end it as
    `interrupted:<reason>`, heat as `interrupted:thermal`, a failed write as
    `interrupted:write_failed`, low storage as `no_space`, a plain `stop()` as `user`.
  - `MicCaptureSource` is an `AVCaptureSession` with the microphone alone, on the app's audio
    session, delivering through the same sink calls as `CameraCaptureSource`.
  - `CaptureFolderBackend` writes `<Application Support>/simple-capture/captures/<session>/` with
    `tracks/camera.mov` and `tracks/mic.mov`, and `capture.json` last and atomically. The Swift
    mirror `CaptureManifest` follows `sc_core::remote_capture::CaptureManifest` field for field
    and keeps unknown keys; its golden fixture is copied from the desktop repo into
    `app/Tests/Capture/Fixtures/` until the engine pin includes it.
- **Alternatives:** `tracks/mic.m4a` as spec §3 names it: `TrackWriter` writes QuickTime files,
  as the Mac's own microphone tracks are (`tracks/mic.mov`), and the manifest names the file, so
  `.mov` keeps one writer and one container (the merge takes the extension from `file`).
  Reusing `RecordingClock` with past instants: it removes pauses, which samples already written
  cannot follow. A separate recorder class for captures: it would copy the writers, the device
  checks and the stop logic.
- **Consequences:** Nothing is wired to the link yet: I4's `MacCaptureSession` creates the
  recorder with `.linked`, calls `sync` on each `cap_sync`, `start(atMac:)`, `pause(atMac:)`,
  `resume(atMac:)` and `stop(atMac:ended:)` on the matching messages (and `stop(atMac: nil,
  ended: "mac_lost")` after 10 minutes without the Mac), reads `elapsedNs`, `state` and `ended`
  for `cap_status`, and checks free space at arm. Whether an audio-only capture session keeps
  running in the background is a device-gate item. After the engine bump that brings desktop
  ADR-086 (D5), the copied fixture should be compared with the engine's.

## ADR-071: Record for this Mac: the phone's capture session, served over the link

- **Status:** Accepted (2026-12-04). The iOS parts I4 and I5 of desktop ADR-086 (the phone as a
  synced microphone and/or camera for a Mac recording), on the engine pin 53c165e (desktop D5
  #37, D6 #40, D7 #41). The Mac side (D8, D9) is built in the desktop repo. Provisional until
  the Feature 2 device gate.
- **Context:** ADR-070 gave the phone a recorder that stamps samples in Mac time. The desktop's
  SCLink (D6) defines the `cap_*` requests, the timed pings (features `capture` and `clock`), TXT
  `cap`, and the `CaptureProvider` protocol a phone's `LinkServer` takes; its
  `DirectoryCaptureProvider` documents the rules the phone must follow (ownership by device id,
  replays answered as before, 2 GB / 500 MB at arm). The listener stops when the app enters the
  background (D.6), which would end a Mic capture with the phone locked.
- **Evidence:** `MacCaptureSessionTests` (11 tests, among them every transition from waiting to merged,
  replays of start, pause, resume and stop, Camera mode with its microphone, the owner taking
  over on a new connection while another Mac hears `busy`, `no_space` at 2 GB / 500 MB, the
  10-minute `mac_lost` rule with an injected clock (armed: put away; recording: stopped and
  saved; another Mac's polls do not count), a call ending the take as `interrupted:call`, a stop
  on the phone as `user`, the audio-interruption reasons, the screen-awake rule, the status
  wording), `CaptureProjectProviderTests` (served
  but never listed, tracks first and `capture.json` last, no dot files, unfinished folders
  `not_ready`, bytes read reported, `done` marks merged, merged ones deleted after 7 days),
  `LinkServiceLoopbackTests.aMacRecordsWithThePhoneAndPullsTheCapture` (a real `LinkClient` with
  the Mac's identity sees TXT `cap=m` and features `capture`/`clock`, times pings, arms, syncs,
  starts, pauses, resumes, stops, replays the stop, pulls `cap-<session>` byte for byte with the
  ordinary pull and says `done`) and `aCaptureHoldsTheListenerAcrossTheBackground`.
- **Decision:**
  - `MacCaptureSession` (main actor, `@Observable`) is the state machine `idle → waiting →
    connected → armed → recording ⇄ paused → finishing → finished | failed`; `MacCaptureLink`
    is the `CaptureProvider` the server takes and hops each request to it. `cap_hello` moves
    waiting to connected. `cap_arm` checks the roles offered, free space (2 GB with a camera,
    500 MB without), begins the audio session, builds `Recorder(timebase: .linked)` with
    `MicCaptureSource` (microphone only) or `CameraCaptureSource` (front or back, always with its
    microphone, which the Mac keeps muted as a backup when the phone is only the camera) and
    `CaptureFolderBackend`, and starts it (the source runs, nothing is written). `cap_sync`,
    `cap_start`, `cap_pause`, `cap_resume` and `cap_stop` map to `sync`, `start(atMac:)`,
    `pause(atMac:)`, `resume(atMac:)` and `stop(atMac:ended: "stopped")`. `cap_cancel` discards
    the live capture or deletes a finished one. Arming the armed session answers the same
    tracks; arming another session while only armed replaces it; while recording it is
    `changed`.
  - A session belongs to the device id that armed it; any connection from that device goes on
    with it (the server already closes its stale connection), another device hears `busy`. The
    mode is entered for one Mac from its Your Devices screen; another Mac's `cap_hello` and
    `cap_arm` hear `not_ready` (a Mac paired before ADR-076 has no device id, and then any Mac
    is accepted).
  - Every request from the owner counts as contact; after 10 minutes without one (checked every
    10 s) a recording stops as `mac_lost` and an armed capture is put away.
  - A call: `RecordAudioSession` reports `AVAudioSession.interruptionNotification` (began) as
    `call` (`mic_muted` for the built-in microphone muted); the session ends the take as
    `interrupted:call` (an armed one is put away). Whichever of the audio-session and the
    capture-session interruption arrives first names the reason.
  - `CaptureStore` lists `<captures>/<session>/` and keeps `.sc-capture.json` beside the files
    (the Mac, its name, its project id, when it was made and merged; a dot file, never sent).
    `CaptureProjectProvider` wraps `LibraryProjectProvider`: `cap-<session>` resolves to a
    finished folder (hashes computed once, as the folder never changes), is never listed, and
    `done` marks it merged; merged captures are deleted 7 days later, checked when the mode is
    entered and at launch.
  - `LinkService` passes `capture:` and the TXT (`cap` while in the mode, updated with
    `setTXT`) to its server. `holdForCapture` is set while a capture is armed, recording, paused
    or finishing: entering the background then leaves the listener running (the `audio`
    background mode keeps a Mic capture alive). When the capture ends in the background, the
    usual grace (a background task, up to 25 s while a device is connected) lets the Mac pull
    before the phone says `bye{background}`.
  - **Screen (I5).** Your Devices › a Mac (any paired Mac; the phone serves the feature, so the
    row shows whether or not the screen reached the Mac) › Record for This Mac: switches Mic for
    Mac and Camera for Mac (Front/Back), remembered, and Start (asks for the microphone, and the
    camera in Camera mode). Then the spec's states: "Choose <iPhone> in the Mac's Camera or
    Microphone menu", "Connected to <Mac>", "Ready", "● Recording 00:42 for <Mac>", "Paused",
    "Saving…", "Sending to <Mac> 40%" (bytes read by the pull), "Done", or the failure, with how a
    take ended when it was not the Mac's stop. Camera mode shows the preview and Dim Screen (a
    black cover, tap to show). Stop Recording Here (asks first) ends the phone's part as `user`;
    Finish leaves the mode (a capture under way stops first, after asking). Leaving the screen
    while only waiting leaves the mode; a capture under way goes on. Not Yet Collected lists
    the other captures the Mac has not merged, each deletable (asks first). The screen stays
    awake (`ScreenAwake` holder `capture`) in the mode, except while a Mic capture records, so
    the phone may lock. `NSMicrophoneUsageDescription` now also names recording for your Mac
    (plan D.6's text, extended as spec §4 asks).
  - **Debug fake.** `-scCaptureFake flow|recording` (debug builds; the existing `-sc…` launch
    argument style rather than the spec's `-capture-fake`) opens the screen for "Test Mac" with
    `CaptureFakeMac`, which calls the session as the link server would and reads the finished
    capture through `CaptureProjectProvider` as a pull would. `CaptureForMacUITests` follows it
    from waiting to done; `AccessibilityAuditUITests.testCaptureForMacAudit` audits the setup
    and recording states.
- **Alternatives:** Making `MacCaptureSession` itself conform to the Sendable `CaptureProvider`
  (an isolated conformance; the adapter keeps the main-actor state simple). A capture index file
  for all folders (a record per folder survives a crash with its files). Accepting any paired
  Mac in the mode (the screen says "Record for this Mac").
- **Consequences:** A capture that ends in the background has about 25 s for the Mac to pull it;
  a longer pull resumes when the app is next opened (the Mac's pending scan, D8). The phone
  serves `capture` and `clock` to every client; old Macs never ask.

## ADR-072: One look with the Mac app

- **Status:** Accepted (2026-12-04). Replaces the red accent of ADR-049's contrast notes.
- **Context:** The owner asked for the two apps' design to match wherever desktop and touch don't
  need to differ. A code audit of both found the phone's accent was red (#C62828 / #FF6B6B)
  while the Mac's is Simple Balance green with red kept for record, stop and destructive actions
  (desktop ADR-053), so on the phone ordinary buttons and selections looked like Delete. Take
  colours, the waveform, marker flags, take numbering, a few icons, the Settings order and some
  labels also differed.
- **Evidence:** the audit (both repos' code, desktop 53c165e); accessibility audit UI tests on
  every screen; unit tests for the Library card line.
- **Decision:**
  - Accent: `AccentColor` is the Mac's green, #176B4B light and #58C795 dark (the Mac's
    `--accent-ink`, for text and icons); a second asset `AccentFill` (#176B4B / #1C7C58, the
    Mac's `--accent`) fills prominent buttons and timeline text spans under white text. No single
    dark-mode green passes 4.5:1 both as text on dark and under white text, which is why the Mac
    splits them too. Record, Stop and destructive buttons stay explicitly red.
  - Timeline: camera takes use the Mac's take palette (purple, orange, pink, green in turn) and
    are numbered "Take 1, 2, …" in recording order as on the Mac; the waveform is the Mac's green
    band with white bars; marker flags are orange (yellow is selection).
  - Icons: blur is `mosaic` everywhere; Share… is `square.and.arrow.up.on.square` everywhere,
    Export `square.and.arrow.up`; the camera device is `video`; recording a camera take is
    "Record Camera…" as on the Mac.
  - Editor: the Export button is the Mac's green "Export…" (icon only at compact width or
    accessibility sizes); the first tool's strip label is "Clip", as the Mac's inspector tab.
  - Library: cards show "date · size" as the Mac's; the "On your Mac" badge uses the accent.
  - Settings › Recording follows the Mac's recorder order: frame rate, resolution, countdown.
    Export quality "Custom" as on the Mac.
  - Kept different on purpose: layouts (Mac sidebar inspector vs phone tool sheets and iPad
    column), native controls on each platform, hover vs context menus and 44 pt targets,
    Dynamic Type vs the Mac's fixed sizes, the full-screen Record screen vs the Mac's floating
    recorder, the Exports screen (the Mac uses Finder), and "Delete" with Recently Deleted vs the
    Mac's "Move to Trash".
- **Alternatives:** keeping the red accent (the Mac moved off red for the same reason in its
  ADR-053).
- **Consequences:** The Mac follows in a desktop PR: Inspector tabs Clip, Text, Camera, Frame,
  Audio; Playback and Timeline menus with the phone's command names; text, blur and devices
  icons; Damaged badges red; timeline lanes in the phone's order.

## ADR-073: The camera's picture in the Mac's preview bubble

- **Status:** Accepted (2026-12-04). The phone's side of desktop ADR-088.
- **Context:** The owner asked that a phone chosen as the Mac's camera show in the Mac's
  preview like a regular camera (as Continuity Camera did). The Mac now draws the phone
  camera's bubble with the same look and handles, and asks the phone for a small picture
  (`cap_preview`, feature `capture_preview`) about four times a second.
- **Evidence:** `PreviewJPEGStoreTests` (1280×720 becomes a ≤256 KiB 320×180 JPEG; frames too
  soon after the last are skipped; a newer picture is waited for up to half a second);
  `aMacRecordsWithThePhoneAndPullsTheCapture` (the feature is listed; `not_ready` before a
  picture; pictures with growing `seq` to a real `LinkClient`); 579 unit tests pass.
- **Decision:** In Camera for Mac the camera delivers frames from the moment the mode starts
  (not only the on-screen preview), and the recorder's tap feeds the same store while
  recording. `PreviewJPEGStore` encodes at most five a second at ≤320 px on the long side
  (JPEG 0.6, smaller if over 256 KiB) and keeps only the newest, in memory. The provider
  offers the feature and answers with the newest picture, `mirrored: false` because the frames
  are as the file records them. The full-quality recording is unchanged: it is still the
  phone's own file, merged after Stop.
- **Alternatives:** a placeholder only (the Mac shows one when there is no picture); streaming
  video (more bandwidth and battery for a framing aid).
- **Consequences:** Encoding a small JPEG five times a second costs little next to recording;
  the camera's orientation is fixed from the start of the mode, as during a take. Device checks:
  MANUAL_TEST "Record for This Mac" and desktop DC12–DC15.

## ADR-074: Forward Delete in the editor

- **Status:** Accepted (2026-12-04).
- **Context:** The Mac's editor deletes on both Delete and Backspace. The phone's editor keys are
  SwiftUI menu commands (`EditorCommands`), one `keyboardShortcut` per button, so only Backspace
  (`KeyEquivalent.delete`) deleted. SwiftUI has no alternate shortcut for a menu item, and a
  second "Delete" item would show twice in the menu bar.
- **Evidence:** `EditorKeyboardTests.forwardDeleteIsAnAlternateForDelete` (Forward Delete is the
  only alternate, it is the Delete command, clashes with no other binding, one Delete in the
  menu). XCUITest does not deliver unmodified Delete keys to the app, so the key itself is a
  device check (MANUAL_TEST keyboard table).
- **Decision:** `EditorKey.alternateKeys` lists extra keys per command (`.delete` →
  `.deleteForward`). The open editor carries `EditorAlternateKeys`: a zero-size, transparent
  button per alternate with that `keyboardShortcut`, hidden from VoiceOver and touches. Both the
  menu command and the alternate run `EditorKeyRouting.run`; the alternate acts on the editor
  the menu commands last saw as focused (`EditorKeyRouting.focused`, set in `EditorCommands`'
  body), so with a sheet or alert over the editor it does nothing, exactly like the menu item.
- **Alternatives:** a second menu item (shows twice); a UIKit `UIKeyCommand` on the app delegate
  (SwiftUI's own delegate is the one in the responder chain, not the adaptor's); a focusable
  editor root with `onKeyPress` (loses the key whenever a text field takes and gives up focus).
- **Consequences:** Adding another alternate key is one line in `alternateKeys`.

## ADR-075: Release readiness: store claims, the speech usage string, extension manifests, the Settings target

- **Status:** Accepted (2026-12-04). Replaces ADR-048's screen-recording rule and required
  sentences (docs/PLAN.md M11.3, trap 33) and ADR-055's "no speech-recognition usage string"
  (docs/PLAN.md M10.2). Answers STATUS owner questions 2, 5 and 6 on the agent's side; the
  device checks stay with the owner.
- **Context:** Since ADR-058 the phone records the screen, so the store text, `check.py` and the
  shared subtitle rule (which failed `--release` on "Screen Recorder & Editor") were out of date,
  and the listing did not mention the device link, Remote, Record for This Mac, Handoff, the
  Record control or Live Activities. ADR-055 left out `NSSpeechRecognitionUsageDescription`
  until a device showed a prompt; a prompt without the key terminates the app. On iOS 26 the
  Library's Settings toolbar button took taps only over a 36 pt frame inside the shared toolbar
  glass. The broadcast and widget extensions are separate binaries that App Store Connect scans.
- **Evidence:** `SC_ARCHIVE_UNSIGNED=1 just archive` (ARCHIVE SUCCEEDED, 0.1.0 (1)); `nm -u` and
  `strings` on the three binaries: the app links `stat`/`fstat`/`lstat`/`fstatat`,
  `NSFileModificationDate`, `NSURLContentModificationDateKey`, `NSURLCreationDateKey`
  (all on files in the app or App Group container: project sizes, the link's hash cache and
  export list, the poster cache, the Exports list, staging cleanup), `mach_absolute_time`, the
  two volume-capacity keys and `NSUserDefaults`/`@AppStorage`; the broadcast and widget
  extensions link none. Pairing uses CryptoKit (X25519, HKDF, AES-GCM, HMAC) and the link
  Network.framework's TLS-PSK; no crypto crate in `rust/Cargo.lock` (only `sha2`, for hashes).
  `appstore/ios/test_check.py`, `PrivacyManifestTests`, `InfoPlistTests`,
  `LibraryUITests.testSettingsToolbarTargetIs44Points`.
- **Decision:**
  - `check.py` drops the screen-claim rule and the "built into your iPhone or iPad" and
    "Settings > Copy to Mac" sentences. It now fails on claims the phone cannot keep (recording
    one app or window; cloud, sync, upload, live streaming, sign-in, unless negated in the same
    sentence) and on hype words, keeps the lengths, banned words, other platforms, formats,
    network wording, contact details and keyword format, adds Apple trademarks in keywords, and
    requires the review notes to name the Local Network prompt, Your Devices, the broadcast
    upload extension and the audio background mode. `--release` checks the shared name and
    subtitle from the engine pin against the same rules; "Screen Recorder & Editor" passes.
  - `NSSpeechRecognitionUsageDescription` is ADR-055's sentence: "simple-capture turns the
    speech in your recording into captions on this device." The app still never asks for
    speech authorization itself.
  - The extensions carry no privacy manifest: they link no required-reason API. The app's
    manifest is unchanged (C617.1 covers file metadata in the app and App Group containers,
    including the dates the Exports list shows and the link sends to the user's own devices).
    `docs/RELEASING.md` scans all three binaries before each release.
  - `ITSAppUsesNonExemptEncryption` stays false: all encryption is the operating system's
    (Network.framework TLS, CryptoKit, Keychain), used to authenticate the user's own devices
    and protect their connection, which Apple lists as exempt from export documentation.
  - The Settings toolbar button is its own 44 × 44 pt glass circle (`.glassEffect(.regular
    .interactive(), in: .circle)`, `.sharedBackgroundVisibility(.hidden)`), so its target no
    longer depends on how a release sizes the shared toolbar glass. The UI test asserts a frame
    of at least 44 × 44 pt and taps 4 pt inside each edge; `just check-ci` no longer skips it, so
    GitHub's iOS 26.5 simulator runs it (ADR-057's exception ends).
  - The camera and local-network usage strings name Record for This Mac and the Remote.
- **Alternatives:** keeping the screen-claim rule with exceptions (it would fail the true
  listing); empty privacy manifests in the extensions (harmless, but they would declare nothing
  and could drift unnoticed; the binary scan is the check); a larger hit area by
  `contentShape` alone (the toolbar glass decided the touch area on iOS 26).
- **Consequences:** The Settings button looks like a separate circle next to the grouped
  toolbar buttons. Whether iPadOS 26.7 takes taps over all of it, and whether Captions prompts,
  are device checks (MANUAL_TEST CAP-2 and the Library section); the gates stay open.

## ADR-076: Screen recordings turn ReplayKit's orientation key as the device's turn

- **Status:** Accepted (2026-12-04). Corrects ADR-058's "turned upright by ReplayKit's
  orientation" mapping after the owner's iPad (iPad8,1, iPadOS 26.7) stored a portrait Screen +
  Camera recording upside down, in the editor and in exports.
- **Context:** The broadcast extension stores the first frame's `RPVideoSampleOrientationKey`
  (a `CGImagePropertyOrientation` raw value) and the importer turns the whole file by it
  (`BroadcastGeometry.orientationTransform`). It read the key as an image-file orientation:
  6 (`.right`) turned 90° clockwise, 8 (`.left`) 90° counter-clockwise. The stored project was
  portrait (1342 × 1920, `frame_pt` 834 × 1194), so the frames were landscape buffers given a
  quarter turn, and the turn was the wrong one: a half turn off.
- **Evidence:**
  - Apple's `CGImagePropertyOrientation` reference: `.left` "The encoded image data is rotated
    90° clockwise from the image's intended display orientation", `.right` "rotated 90°
    counter-clockwise". Read that way, 6 needs a clockwise turn, which is what the app did.
  - Apple's `RPVideoSampleOrientationKey` reference says only "The sample attachment key that
    describes the video orientation" (and marks it deprecated in the 27.0 SDKs, "No longer
    supported"). In practice ReplayKit names how the device is turned, the opposite sense for
    the quarter turns.
  - WebRTC's screen capturer for broadcast extensions (react-native-webrtc
    `ios/RCTWebRTC/ScreenCapturer.m`, fed raw key values by Jitsi's `SampleUploader.swift`)
    maps `kCGImagePropertyOrientationLeft` to `RTCVideoRotation_90`, `Down` to `_180`,
    `Right` to `_270`; WebRTC's rotations are clockwise. An Apple Developer Forums answer
    (thread 126205) draws a `.right` buffer with CoreImage's `.left`.
  - The owner's recording: a half turn off in portrait is exactly what swapping the two quarter
    turns gives for landscape buffers. No simulator can deliver ReplayKit buffers, so this is a
    ★ device check (MANUAL_TEST screen recording step 4, all four orientations).
- **Decision:**
  - `.left` (8, and 5) turns 90° clockwise; `.right` (6, and 7) 90° counter-clockwise; `.down`
    (3, 4) a half turn; anything else is upright. The comments cite the sources above; the
    `BroadcastTests` geometry expectations that encoded the old reading are replaced, saying why.
  - For the next device test the project keeps the raw facts: `recording_begin`'s `screen`
    takes an optional `capture` (`orientation`, `natural_px`, `orientation_changes`), copied
    into `recording.extra["ios"]` next to `"origin":"broadcast"`. Additive: older apps and the
    Mac ignore the extra keys; an older spec without `capture` writes the same extra as before.
  - A change of the key while recording is logged (`os.Logger`, category `broadcast`) and kept
    in the manifest (`orientationChanges`, at most 64) and in the project; the picture keeps the
    first frame's turn. Turning mid-file would need a variable output size or letterboxing in
    the transcoder and a second segment, which is not cheap.
- **Alternatives:** inferring the turn from the buffer's shape against the screen's portrait
  size (does not tell 90° from 270°); turning every frame in the extension (memory limit,
  ADR-058); trusting the image-file reading and blaming the device (contradicts every working
  broadcast extension found).
- **Consequences:** iPhone landscape recordings change direction too; MANUAL_TEST step 4 now
  covers all four orientations on both an iPhone and an iPad. A recording turned mid-way shows
  the later part sideways, and `recording.ios.orientation_changes` says so.

## ADR-077: Add Yourself never runs over an open editor

- **Status:** Accepted (2026-12-04). Changes ADR-063's arrival rule for Screen + Camera "right
  after" (Add Yourself opened over the editor) after the owner's iPad showed the editor without
  the camera for 15-30 s.
- **Context:** `AppRouter.open(_:)` pushed the editor on the new recording and presented Add
  Yourself over it, so the editor opened the project before `add_tracks` added the camera.
  `AddYourselfSession.start` closes the engine's editor session, but the SwiftUI `EditorScreen`
  stayed in the stack; on finish `openEditor` set the same route again and SwiftUI kept the stale
  screen until something reloaded it. That editor could also write its old document over the
  added tracks.
- **Evidence:** the owner's report; `finished(with:)` → `openEditor(dir)` with `path` already
  `[.editor(dir)]` is no change to SwiftUI's `NavigationStack`.
- **Decision:**
  - Presenting Add Yourself always empties the navigation path (the Library, from the Library
    menu, or the newest project) so no editor is open on any project while `add_tracks` runs.
  - A camera arrival presents Add Yourself over the Library and remembers the recording
    (`addYourselfArrival`). Finishing opens the editor fresh on it (a new route); cancelling, or
    closing after an error, also opens the editor on the recording, as before. Any other
    presentation, `openEditor` or `showLibrary` forgets it; a rename moves it.
  - Debug `-scScreen add-yourself-arrival` routes the newest project through `arrive` with the
    front camera, for the UI tests.
- **Alternatives:** reloading the open editor after `add_tracks` (the stale view could still
  save first, and the editor would show a camera-less project under the cover); giving the route
  a generation number to force a new view (keeps an editor open during `add_tracks`).
- **Consequences:** While Add Yourself runs after a recording, the Library is underneath. Tests:
  `AppRouterTests` (arrival, cancel, pending arrival, open editor closed, forgetting) and
  `AddYourselfUITests` (the editor opens with `cam=1` after the take; cancel opens it with
  `cam=0`).

## ADR-078: The copy Live Activity goes stale when the app stops

- **Status:** Accepted (2026-12-04). Amends ADR-064.
- **Context:** Each copy update set `startedAt` to now and no `staleDate`. When iOS suspended
  the app mid-copy the Lock Screen and Dynamic Island kept the last percent as if the copy were
  still running.
- **Evidence:** `ControlRequestsTests` (`startedAt` is kept for the activity's life and reset
  for the next copy; every update's stale date is 60 s after it). The Lock Screen itself is a
  device check (MANUAL_TEST CH7).
- **Decision:** `CopyActivityClock` keeps the time of the activity's first update and stamps
  every update with `staleDate = now + 60 s`. Updates come about once a second while bytes
  move, so 60 s without one means the app stopped. The widget shows "Paused. Open
  simple-capture to carry on." (and a pause symbol in the compact Island) while
  `context.isStale`. The recording activity is unchanged: the broadcast extension keeps
  recording while the app is suspended.
- **Alternatives:** ending the activity on entering the background (a copy that finishes in the
  background grace time would lose its progress); push updates (need a server).
- **Consequences:** A copy stalled for a minute in the foreground (no bytes moving) also reads
  Paused until the next update.

## ADR-079: Copy an export to the pasteboard

- **Status:** Accepted (2026-12-04).
- **Context:** The Mac offers Copy after an export (the file on the clipboard, desktop
  `copy_file`). The phone had Share… only.
- **Evidence:** `ExportClipboardTests` (an MP4 and a GIF on a private pasteboard carry their
  file type and name); `ExportsUITests.testCopyPutsTheVideoOnThePasteboard`.
- **Decision:** "Copy" (`doc.on.doc`) in each Exports row's menu, context menu and VoiceOver
  actions, and next to Share… after an export kept in Exports. `ExportClipboard.copy` puts an
  `NSItemProvider(contentsOf:)` on `UIPasteboard.general`: the file's own type, loaded only when
  another app pastes, so a large video is never read into memory. A short message (and a
  VoiceOver announcement) says it was copied.
- **Alternatives:** `setData` with the whole file (memory for a long video); a URL string (not
  a file other apps can paste).
- **Consequences:** iOS shows its paste permission prompt in the app that pastes, as for any
  copied file.

## ADR-080: USB cameras on an iPad for camera takes and Add Yourself

- **Status:** Accepted (2026-12-04).
- **Context:** iPadOS 17 and later lists USB (UVC) cameras as `AVCaptureDevice.DeviceType
  .external`. The Mac records from any camera; the phone's camera take and Add Yourself offered
  only Front and Back.
- **Evidence:** `CameraChoiceTests` on a fake device list (order, falling back to Front when the
  chosen camera is unplugged, matching by id, options passed to the capture source, the list
  following connect and disconnect notifications). The simulator has no cameras, so recording
  from a USB camera is a device check (MANUAL_TEST UC1-UC3).
- **Decision:** `CameraChoice` is Front, Back, or `external(id, name)`. `ExternalCameras` lists
  `DiscoverySession([.external])` and refreshes on `wasConnected`/`wasDisconnected`. The take
  sheet keeps its Front/Back segmented control and becomes a menu (names can be long) when a
  USB camera is connected; Add Yourself shows a Camera menu on its confirm page only then. A
  chosen camera that is unplugged falls back to Front. `CameraCaptureSource.Options.deviceID`
  opens that device alone; without an exact 1080p 4:2:0 format it uses the `.high` preset. A USB
  camera's bubble starts mirrored, like the front camera's (Camera › Mirror changes it).
  `BroadcastRequest.Camera`, shared with the broadcast extension, is unchanged; Screen + Camera
  and Record keep the built-in cameras.
- **Alternatives:** offering USB cameras in Record too (a two-camera session cannot include an
  external camera; left for later).
- **Consequences:** No entitlement or Info.plist change: the camera permission covers USB cameras.

## ADR-081: A name for this device in Your Devices

- **Status:** Accepted (2026-12-04).
- **Context:** Without the user-assigned-device-name entitlement iOS reports only "iPhone" or
  "iPad" as `UIDevice.name`, so every phone looked the same on the Mac and on other devices.
  The entitlement is Apple-granted and an entitlement change is the owner's, so the app keeps
  its own name.
- **Evidence:** `LinkDeviceNameTests` (default, trimmed, empty goes back, typing the default
  stores nothing, cut to 63 UTF-8 bytes at a whole character);
  `LinkServiceLoopbackTests.aPairedDeviceSeesTheNewNameWhenItConnects` (a paired `LinkClient`
  gets the new name in `hello_ok` on its next connection).
- **Decision:** Your Devices has a Name field (when copying is on), saved on Return or when it
  loses focus, in `UserDefaults` `link.deviceName`; empty means the model name.
  `LinkDeviceDescription.name` reads it; `LinkService.ownIdentity` (`hello`, `pair`), the
  listener's `DeviceInfo` (`hello_ok`, `pair_ok`) and its Bonjour service name use it.
  Renaming restarts the listener when no device is connected (otherwise the name applies the
  next time it starts). Key storage and pairing are untouched.
- **Compatibility (owner rule: every phone version works with every Mac version):** nothing new
  goes on the wire. The name travels only in the existing `device_name` fields of `hello`,
  `hello_ok`, `pair` and `pair_ok` and as the Bonjour service name, all of which older phones
  and Macs already read. Both apps find a paired device by its TXT `id` (`PeerStore.serviceID`,
  `DeviceLinks.online`), never by the service name, so a renamed device is still found by an
  older Mac or phone, whether or not that side ever updates the name it stored.
- **Alternatives:** the user-assigned-device-name entitlement (Apple grants it on request; an
  entitlement change).
- **Consequences:** The Mac stores a peer's name only when pairing (`PeerStore.save` in
  `LinkCompanion` pair paths; `emitDevices` lists `peers.json`'s `device_name`), and so does
  the phone (`LinkService.savePeer`). Devices paired before a rename keep showing the old name
  until they pair again. Updating the stored name from `hello_ok` is a desktop follow-up (STATUS
  "Questions for the owner" 10); the phone's own peer list would follow with the per-pair-key
  change.

## ADR-082: Select several projects in the Library

- **Status:** Accepted (2026-12-04). The phone's side of the Mac Library's multi-select.
- **Context:** The Mac's Library selects several projects at once; the phone acted on one
  project at a time through its context menu.
- **Evidence:** `LibrarySelectionTests` (pick and unpick, Select All and Deselect All,
  forgetting projects that leave the list, which projects each action takes, wording, several
  deletes with one reload, a failure stops and is shown);
  `LibraryUITests.testSelectModeDeletesAfterAsking` (with an accessibility audit in Select
  mode; Done and Select All are excused like the other system text bar buttons).
- **Decision:** As in Files, Select is the first item of the Library's ⋯ menu, which also holds
  Sort By (the former Sort button; VoiceOver reads "More, Sorted Newest First"). Select is
  offered when there are projects. In Select mode the other bar buttons give way to Select All /
  Deselect All and Done, the title counts the picked projects, a tap picks or unpicks a card (a
  check in a circle, a green ring, VoiceOver's Selected trait), and context menus are off. The
  bottom bar becomes Share, Send to Device (when the device link exists) and Delete. Share and
  Send take the picked projects that can be opened; Delete takes all but a take still being
  written, asks first ("Delete 3 Projects?"), moves them to Recently Deleted one by one with one
  reload, and ends Select mode. `SendItem.projects` sends the projects one after another on one
  connection with the existing push, and stops at the first failure.
- **Alternatives:** a Select bar button as in Photos (a fifth bar button pushed Exports and
  Settings into the bar's overflow menu on iPhone, and a text bar button fails the Dynamic Type
  and contrast audits); `List` edit mode (the Library is a grid).
- **Consequences:** Export, Rename and Add Yourself stay one project at a time, as on the Mac.
  Nothing new crosses the device link, so older Macs and phones receive each project as before.

## ADR-083: GeoMath and TimelineMath stay Swift ports

- **Status:** Accepted (2026-12-04).
- **Context:** `app/Sources/Editor/Camera/GeoMath.swift` re-implements parts of `sc_geometry`
  (camera rects, corner/clamp/snap centre, shape size, fit, stage fit), and
  `Editor/Timeline/TimelineMath.swift` ports the desktop UI's timeline maths. The question was
  whether sc-mobile already exposes these through UniFFI, so the ports could be replaced.
- **Evidence:** sc-mobile's `#[uniffi::export]` items are `engine_version`, `Counter`,
  `ping_from_thread`, `text_smoke`, `lab_decode`, `LabRender`, `Engine`, `EditorSession`
  (JSON `call`) and `ExportRun`; none exposes a geometry function or type. `TimelineMath` ports
  `engine/ui/src/lib/editor.ts` and `Timeline.svelte`, which have no Rust counterpart at all.
  `GeometryTests` already checks the Swift camera maths against the Rust crate's own table
  (`engine/crates/geometry/tests/camera_cases.json`) on every test run, so an engine bump that
  changes `sc_geometry` fails the phone's tests. Of GeoMath's functions only `cameraRects`,
  `cornerCenter`, `clampCenter`, `snapCenter`, `shapeSize`, `containFit`, `naturalCanvas`,
  `stageFit`, `stageOrigin` and the ratio helpers are called from app code.
- **Decision:** Keep both files. Replacing them means new UniFFI records (`SizePx`, `Ratio`,
  `CameraPose`, `RectPt`, `Corner`) and functions in sc-mobile, a generated-binding change, and
  FFI calls from SwiftUI gesture and layout code that runs every frame, for maths that is
  already pinned to the Rust table by tests. That is not a small, safe change.
- **Alternatives:** export the camera functions from sc-mobile (worth it only if the shared
  table stops being enough, for example when `sc_geometry` gains behaviour the table does not
  cover); delete the ported-but-unused region and fit helpers (they mirror the desktop tables and
  are covered by `GeometryTests`; left for a dead-code pass that the owner asks for).
- **Consequences:** When `sc_geometry` changes, the engine bump must update GeoMath in the same
  commit; `GeometryTests` makes that impossible to miss.
## ADR-084: Add Yourself places the camera bubble on the first frame before recording

- **Status:** Accepted (2026-12-04). Owner (Screen + Camera on the iPad, the camera recorded
  right after the screen): "before camera recording in that scenario, you should show the
  screen preview with a keyframe from the screen recording first so you can compose. That way
  you can move the selfie recording to where you want and put it in the frame you want."
  Changes docs/PLAN.md D.7 / M7.4's confirm step; applies to Add Yourself from the Library too.
- **Context:** Add Yourself showed a text confirm step, then a fixed bubble in a corner while
  recording; `add_tracks` put the camera at the default key (centre about (0.91, 0.84), size
  0.26). Where the user's face lands was only fixable afterwards in the editor.
- **Evidence:** the owner's request. The editor's bubble geometry (`CameraBubbleGeometry`,
  `PreviewMapping`, `Geo`) is a port of the desktop's and already works on any canvas drawn
  aspect-fit.
- **Decision:**
  - The confirm step becomes a composing step: the engine renders the project's first frame
    as the editor and exports frame it (new app action `compose_still`: screen and background
    at timeline time 0, long side 1280 px, plus where the screen landed), drawn aspect-fit like
    the editor's preview. The bubble starts at the engine's `default_camera_key`, in its shape.
  - The bubble moves, snaps and resizes with the editor's rules (drag the body, drag a corner,
    pinch; the size and centre limits and the 12 pt snapping) through the same
    `CameraBubbleGeometry` functions; VoiceOver adjusts its size in 2 % steps and moves it to a
    corner, as on the editor's bubble.
  - The camera starts when the composing step opens (`AddYourselfSession.prepare`), so the
    bubble shows the live camera; samples are dropped until Start sets `T`. Without camera
    access, in the simulator, or after an interruption it shows a placeholder and Start starts
    the camera as before. Leaving the app lets the camera go; it starts again on return.
    Choosing another camera in the composing step (a USB camera, ADR-080) restarts the
    preview on it; Start never records with a camera that is no longer chosen.
  - `add_tracks` takes an optional `placement` (`center_norm`, `size_norm`) that becomes the
    `cam0` overlay's first keyframe, kept inside the canvas and the size limits. Absent (an
    older app), the default placement is used: additive, the golden spec fixture is unchanged.
  - While recording, the clip plays where the screen sits on the canvas, over the composed
    frame, and the bubble shows where it was placed. Without the composed frame (it could not be
    rendered) Add Yourself looks as before.
- **Alternatives:** a frame from `AVAssetImageGenerator` aspect-fit by itself (would not match
  a canvas whose shape or background differs from the screen); opening the editor first and
  placing the bubble there (the take must exist before the bubble does); a shape picker (kept
  out to keep the step simple: the editor's Camera panel changes the shape).
- **Consequences:** The camera runs a little longer (while the user places the bubble). The
  first frame of a screen recording is often simple-capture's own Record screen; it still shows
  the canvas and where the screen sits. Tests: `the_bubble_starts_where_it_was_placed`,
  `compose_still_renders_the_first_frame_and_the_screen_rect`, `AddYourselfPlacementTests`,
  `AddYourselfTests.aPreparedTakeStartsWhereTheBubbleWasPlaced` and
  `AddYourselfUITests.testPlaceTheBubbleThenRecord`; on a device, MANUAL_TEST Add Yourself 11a
  to 11c.

## ADR-085: The phone adopts pair keys, served progress and cached push hashes (desktop ADR-091)

- **Status:** Accepted (2026-12-04). Adopts desktop ADR-091 (#47 fc00b4e, #52 d1f4fe8, #54
  fc12414) after `just engine-bump fc12414`. Replaces, for devices that pair with this build on
  both sides, docs/PLAN.md G.5 "Keys" (one link key; only Forget All stops a forgotten device)
  and Forget's "it can still connect until Forget All Devices"; G.5's normal mode stays for
  every device paired before. Provisional until ★ Gate D6.
- **Context:** Forget on the phone deleted its row and key, but the forgotten device still held
  the phone's one link key and could connect until Forget All Devices. The phone showed nothing
  while another device copied with it ("Connected to …" only), and each push hashed every file
  again although `LinkHashCache` had the hashes. SCLink at fc12414 offers per-pair keys
  (opt-in), `transferProgress`/`transferEnded` events and `PushHashes`. The owner's rule
  (cross-version compatibility, 2026-12-04) requires every older Mac and phone to keep working.
- **Evidence:** `DeviceLinksTests` (two phones pair by a typed code with one pair key both keep,
  no link key handed over and none accepted; a phone of the build before (`usesPairKeys` off)
  pairs the ADR-076 way and copies both ways, and after it updates the same `peers.json`
  without `key_id` keeps working both ways; a project is pushed with cached hashes (no file read
  to hash), and a stale cached hash is refused by the receiver and sent again without hashes),
  `LinkServiceLoopbackTests` (a G.5 Mac still pairs and connects with the link key; a Mac with
  pair keys pairs, is renamed by its `hello`, and Forget closes its connection and refuses the
  next while the G.5 Mac keeps working; forgetting the last G.5 Mac replaces the link key; the
  served bytes of a push and an export pull are reported and cleared), `ServedProgressTests`,
  `LinkKeyAndPeersTests.anOlderPeersFileWithoutKeyIDLoadsAndKeepsItsFields`, `LinkUITests` (the
  G.5 Mac's row says it was paired by an earlier version; a pair-key Mac forgotten from the list
  loses its connection) and `SendToDeviceUITests`. Device checks: docs/MANUAL_TEST.md PK1-PK8.
- **Decision:**
  - **Pair keys on.** `DeviceLinks.clientOptions.usesPairKeys` and the listener's
    `offersPairKeys` follow `LinkService.Options.usesPairKeys` (true; tests turn it off to play
    the previous build). Either side without `pair_keys` pairs the ADR-076 or G.5 way, as
    before.
  - **Storage.** `PairedMac` gains optional `key_id` (absent in older files, which load as
    before; written only when set). The pair secret goes in the existing `peerKey(deviceID)`
    Keychain item; with `key_id` that item is the pair's secret, else the device's link key.
    `keyID` comes from `pairedBothWays(Peer)` and from `LinkClient.pair`'s result. The phone
    that shows the code now saves the peer inside `pair`'s `persist`, so the other device
    records it only after it is kept (ADR-091's confirmation order).
  - **Listener.** `LinkService.serverKeys()` (as `PeerStore.serverKeys`): every pair key, and
    `acceptsLinkKey` while any paired device has no `key_id`, a G.5 Mac paired one way
    included. The listener is made with them, and `setKeys` runs after every pairing and
    Forget. A listener's link key is fixed when it starts, so one that must accept a link key
    replaced since starts again.
  - **Client.** `DeviceLinks.connect` and `remoteClient` (copy, Send to Device, Handoff and the
    remote all go through them) connect with `LinkClient.connect(to:credential:options:)`:
    `.pairKey` for a device with `key_id`, `.linkKey` otherwise. "Record for This Mac" is the
    phone serving, so it uses the listener's keys.
  - **Forget.** Deletes the device's key and row and calls `setKeys`: a pair-key device's open
    connection ends and its next handshake fails. When the forgotten device used the link key
    and none that does remains, the phone replaces its link key (`LinkKeyStore.replace()`),
    which is then not accepted. Forget All Devices is unchanged. A device without `key_id`
    shows, in the Mac's words: "Paired by an earlier version of simple-capture: forgetting it
    here may not stop it reaching this iPhone. To fix that, update simple-capture on it and pair
    again."
  - **Names.** SCLink's `PeerStore.update` is the Mac's store; the phone keeps its own
    `peers.json`, so `LinkPeerFile.update(deviceID:name:model:)` does the same: a paired device's
    `hello` (`identified`) or `hello_ok` (connecting to it) renames it; empty values keep what
    is stored; a pair-key device only by a connection that proved its key.
  - **Served progress.** `transferProgress`/`transferEnded` feed `ServedProgressList`, one entry
    per id with `TransferRate`'s pace; `project:cap-…` is left out (Record for This Mac has its
    own screen). Your Devices' status shows a row with a bar per item in the Mac's words
    ("Receiving “Walk” from Ada’s Mac · 120 MB of 1.2 GB · About 2 minutes left", "Ada’s Mac is
    copying “Walk” · …"; a project copied from here is named by its Library title). A push into
    the phone also shows in the app-wide transfer banner (no Cancel: the sender cancels) and the
    copying Live Activity, after this device's own copies. Entries clear when the listener stops.
  - **Pushes with cached hashes.** A project push passes `PushHashes` from `LinkHashCache`, keyed
    as `LibraryProjectProvider` keys it (folder name and path, size, modification time read at
    the time). If the push fails with `io` (the receiver refused a stale hash), the project's
    cached entries are dropped and the push runs once more without hashes. Videos are hashed by
    SCLink as before.
  - **Silences.** The bump also moves the editor's `silences` defaults to the shared
    `sc_core::silence::DEFAULT_MIN_MS`/`DEFAULT_PAD_MS` (desktop f71c8b9; the phone's panel
    always sends `min_ms`).
- **Alternatives:** Using SCLink's `PeerStore` for the phone's peers (a second file format to
  migrate; the phone keeps names and keys apart, keys only in the Keychain); replacing the link
  key on every Forget (would cut off every other device paired the earlier way); hiding Forget
  for old pairings (it still removes them from this side and, for the last one, retires the
  link key).
- **Consequences:** A phone and Mac of this build that pair again get pair keys and Forget
  revokes; every pairing made before keeps the link keys until it is paired again, both ways,
  and an older Mac or phone pairs and copies exactly as before (nothing on the wire changes
  unless both advertise `pair_keys`). Forgetting the last old-way device retires the link key,
  so a device forgotten in an earlier build is locked out then too.

## ADR-086: A synthetic Library for the App Store screenshots

- **Status:** Accepted (2026-12-05). Adds to docs/PLAN.md M11.3 ("`just store-shots` writes 6.9-inch
  and 13-inch PNGs" from the debug build's demo project); debug builds only.
- **Context:** The screenshots showed the M1.2 demo project (a navy rectangle, a white band and an
  orange circle for the camera) alone in the Library. That proves the pipeline but is not store
  material, and the store text promises an editor with titles, captions, blur and a camera bubble.
- **Evidence:** the PNGs from `just store-shots`, looked at one by one; the host test
  `rust/sc-mobile/tests/store_demo.rs`.
- **Decision:**
  - `debug_make_store_demo` (`rust/sc-mobile/src/store_demo/`, `#[cfg(debug_assertions)]`) writes
    six finalized projects: "Quarterly plan" (newest; 34 s at 30 fps; portrait 1080 × 1920 with
    `portrait: true`, else 1920 × 1200) and five older ones at 2 fps on 1440 × 900 (16:10, the
    Library card's shape) with varied titles, dates, lengths and colours. Screens are made-up app
    pages drawn with a small signed-distance painter and `sc_text` (bundled Inter), in the Mac's
    green and neutral palette (iOS ADR-072) for the main one; each has four states four seconds
    apart (a highlighted row, bar or card) and a moving pointer dot, so thumbnails differ. The
    camera is an illustrated person on a soft gradient who blinks, sways and opens their mouth
    with a voice-like synthetic microphone track (which also gives the timeline a speech
    waveform). No real people, apps or brands; the email address is on example.com.
  - "Quarterly plan" is edited only through `sc_core` edit ops on a `History`, as the editor
    does: `DeleteRange` twice and `Split` (four clips), `UpsertText` (a boxed title, id
    `store-title`), `UpsertRedaction` (pixelate over the email line, id `store-email`) and
    `captions::apply_transcript` with a scripted transcript; the recording gets two markers and
    a bordered, shadowed bubble. The writers are the M1.2 demo's (HEVC, H.264, then `.sctrk`),
    the three tracks written in parallel.
  - Swift: `-scDemo store` makes it (portrait on iPhone) unless "Quarterly plan" exists;
    `-scSeek <s>` and `-scSelect text:<id>|blur:<id>` set the editor's playhead and selection;
    `-scExportMadeFor <id>` starts the Export sheet on a "Made for" choice. With
    `-scStoreShots 1` the app writes `tmp/store-shot-ready` once the editor has drawn a frame
    (other screens: three seconds after routing), and `scripts/store-shots.sh` waits for that
    file before each screenshot instead of a fixed sleep (a fixed 30 s once caught a black
    preview).
  - Shots: editor with title, caption and bubble (iPad: Text inspector on the title), Library,
    Record, Export ("TikTok, Reels & Shorts" on iPhone, "YouTube" on iPad), dark editor (iPad:
    Camera inspector; the Captions one says recognition is unavailable in the simulator). `-scDemo 1` and `-scDemo camera` are unchanged for the UI tests.
  - Found on the way, a user-facing fix: "TikTok, Reels & Shorts" sets a long side of 1920 that
    the MP4 Size menu did not list, so the menu showed blank; `ExportChoices.sizeOptions` now adds
    "Long side N" for the current long side when it is missing (the desktop's menu has the same
    gap).
- **Alternatives:** Bundling pre-rendered video (binary assets in a public repo, and the
  synthetic-only rule); drawing with `skia-safe` directly (a new direct dependency of sc-mobile);
  building the edits as hand-written JSON (could drift from what the editor makes).
- **Consequences:** The first store shot on each simulator spends about 20–60 s writing the
  Library. None of this is in release builds: the module, the action and the launch arguments
  are all behind `debug_assertions` / `#if DEBUG`.

## ADR-087: Messages after a denied permission say what is off, never "Allow"

- **Status:** Accepted (2026-12-22).
- **Context:** App Review rejected the Mac app 0.1.0 (4) under guideline 5.1.1(iv) because the
  button before each permission request said "Allow…" and other screens told people to allow a
  permission (desktop ADR-095). This app shares the wording style and will meet the same review.
- **Evidence:** The rejection of 2026-12-22 and Apple's Human Interface Guidelines, Privacy,
  "Pre-alert screens, windows, or views".
- **Decision:** The explainer cards already say "Continue". The messages after a refusal now say
  which access is missing and "You can change this in Settings", next to the Open Settings button.
  The Lab (debug builds) is left alone.
- **Alternatives:** Keep "Allow … in Settings" (the reviewers objected to directing people to
  allow access).
- **Consequences:** The cards' second buttons, "Not Now" and "Record Without Sound", are still
  there; see docs/STATUS.md, Questions for the owner 11.

## ADR-088: The engine pin may be on desktop release/0.2 until 0.2.0 is on main

- **Status:** Accepted (2026-12-22). Extends docs/PLAN.md D.3.
- **Context:** Desktop v0.1.1 is v0.1.0 plus the App Review fix and dependency updates, and desktop
  `main` returns to it. The owner put the 0.2.0 work, which this app builds on, on `release/0.2`
  with its own pull request (simple-capture#66), rebased on v0.1.1.
- **Evidence:** The last pin, fc12414, fails `just deny` (RUSTSEC-2026-0649, RUSTSEC-2026-0650,
  RUSTSEC-2026-0659 and a yanked serde). `scripts/check-lock.sh` ties the versions here to the
  engine's, so the fix is an engine with the updated lock file.
- **Decision:** `check-engine.sh`, `engine-bump.sh`, `doctor.sh` and CI accept a commit on desktop
  `main` or on `release/0.2`, and nothing else.
- **Alternatives:** `SC_ALLOW_PROVISIONAL_PIN=1` (accepts any commit); stay on fc12414 (fails the
  advisory check); wait for 0.2.0 to merge (the app stays on vulnerable versions).
- **Consequences:** When simple-capture#66 is merged into `main` with a merge commit the pin is on
  `main` again; then remove `release/0.2` from the four places. A squash merge or a rewritten
  `release/0.2` needs a new `just engine-bump`.

## ADR-089: Send Back replaces the original on the device it came from

- **Status:** Accepted (2026-12-23). The phone's half of desktop ADR-096, on engine pin f5d6814.
- **Context:** An edited copy sent to the Mac arrived beside its original as "Project 2". The owner
  asked for it to replace the original with a backup.
- **Evidence:** `a_project_sent_back_replaces_its_original` (engine) and
  `anEditedCopyGoesBackInPlaceOfTheOriginal` (two devices over loopback, a peer without the feature,
  and an original changed meanwhile).
- **Decision:** For a project whose `imported_from.device_id` is a paired device, Send to Device
  offers "Send Back to <device>" above the ordinary copy and says what happens to the original. It
  sends `put_begin.replaces`. When the other device does not list `send_back`, nothing is sent and
  the message says to update it or send a copy. The phone receives send backs too; originals go to
  Recently Deleted. After a replacement the copy's `imported_from.rev` follows the original, so it
  can be sent back again.
- **Alternatives:** Always replace (an unexpected loss of the original); fall back to a copy on an
  older device (the button would not do what it says).
- **Consequences:** An original open in an editor is refused with "Close it there, then send it back
  again".

## ADR-090: A copy started on the phone goes on after it locks

- **Status:** Accepted (2026-12-23). Provisional until MANUAL_TEST SC1 to SC4 on a device: the
  simulator does not lock or suspend the app as a phone does.
- **Context:** A copy had about 30 s after the phone locked.
- **Evidence:** Apple's `BGContinuedProcessingTask` documentation and the iOS 27.2 SDK header
  `BGTaskRequest.h` (wildcard identifiers; CPU and network need no entitlement; only work a person
  started). `ContinuedCopyTests` run the lifecycle with a fake system.
- **Decision:** `ContinuedCopy` holds one task for all copies this device starts, with a fresh
  identifier under `com.simplecapture.desktop.copy.` each time, real progress, and a 3 s pause before
  ending so several projects share it. iOS's Stop ends the copy; what was sent is kept and trying
  again carries on. When iOS refuses, the copy gets the earlier background time. iOS shows the task's
  progress, so the app's own Live Activity is not shown at the same time.
- **Alternatives:** A silent audio session to stay awake (App Review guideline 2.5.4 forbids it);
  asking for a task when a Mac starts the copy (nobody acted on the phone, which the API requires).
- **Consequences:** `BGTaskSchedulerPermittedIdentifiers` in Info.plist. A copy the Mac starts still
  needs the phone awake. Closing the app in the app switcher ends the copy.

## ADR-091: New recordings can go to one device by themselves

- **Status:** Accepted (2026-12-23).
- **Context:** The owner asked for new recordings to reach the Mac without a tap each time.
- **Evidence:** `newRecordingsGoToTheChosenDevice` and `newRecordingsAreAnnouncedOnce`.
- **Decision:** Your Devices › New Recordings › Send To, off by default. Camera takes and screen
  recordings (a Screen + Camera one once its camera is settled) are cloned into
  `Application Support/simple-capture/link/outbox`, which takes no space while the original exists and keeps the recording
  as recorded, and sent oldest first while the app is open and the device nearby. It waits while a
  sheet or a recording is open, because a second connection to a device closes the first. Deleted
  recordings are dropped, a cancelled copy waits for Try Again, and turning it off empties the queue.
  Changed by ADR-093.
- **Alternatives:** Sending the Library folder itself (the editor changes it while it is sent); a
  background schedule (iOS does not promise when, and the devices must both be awake).
- **Consequences:** An edited original and its waiting clone take the space of what differs.
  Imports, and Add Yourself on an older project, are not sent.

## ADR-092: One button before each iOS prompt, and no feature asks for more than it needs

- **Status:** Accepted (2026-12-23). Closes Questions for the owner 11; changes ADR-071 (the camera's
  microphone) and the refusal rules of the Record and Add Yourself screens.
- **Context:** The owner asked to fix "Not Now" and anything else App Review might reject.
- **Evidence:** App Review Guidelines 2.3.1, 2.5.4, 2.5.14, 5.1.1(i), (iii) and (iv), and Human
  Interface Guidelines, Privacy ("Include only one button and make it clear that it opens the system
  alert"; no close or cancel), read on 2026-12-23. The two extensions import no required-reason API
  (`nm -u` on the 2026-12-05 archive), so they need no privacy manifest.
- **Decision:**
  - The explainer cards have only Continue. A refusal in the iOS prompt records without sound, or
    shows "Camera access is off".
  - That card also offers Record the Screen Instead: the source picker was hidden there and the
    camera choice remembered, so refusing the camera shut people out of screen recording.
  - Add Yourself and camera takes no longer need the microphone; they say that there is no sound.
  - Record for This Mac with only the camera chosen neither asks for the microphone nor records it.
    Before, it recorded a muted backup that the screen did not mention.
  - Settings › About shows the support address as text, and the privacy policy has a Contact part.
    It is not a link, so `just netcheck` stays as strict as it was.
  - The review notes describe the background task, Send Back and New Recordings.
- **Alternatives:** Removing the cards and showing the iOS prompt directly (the cards say what the
  second camera and the microphone are for, and Apple accepts one with a single button).
- **Consequences:** A camera capture for a Mac without the microphone has no audio track; every Mac
  version adds the tracks it gets (`merge_capture`). Lip-sync by ear then needs the Mac's own sound.

## ADR-093: What the adversarial review of ADR-090 to ADR-092 changed

- **Status:** Accepted (2026-12-23). Changes ADR-090, ADR-091 and ADR-092, and the phone's side of
  desktop ADR-096.
- **Context:** The owner asked for an adversarial review before more was built. Three reviewers read
  the changes; each finding was checked against the code, and the serious ones were reproduced.
- **Evidence:** `AutoSendTests`, `AddYourselfTests`, `MacCaptureSessionTests`, `AppShellTests`,
  `rust/sc-mobile/tests/library.rs`, and the desktop `landing::` tests.
- **Decision:**
  - New Recordings: Off, another device or Forget stops the copy under way at once, and Forget turns
    it off. A take is queued when it is saved, whatever is on screen; a Screen + Camera recording
    waits, across launches, until its camera is added or refused. A recording that fails lets the
    next one go first. A cancelled copy is marked `held` and only Try Again clears it. Sending no
    longer waits for open sheets (the reason in ADR-091 was wrong: a device accepts several
    connections, one per item), only for the full-screen recorders and Export.
  - Copies the app starts by itself never ask for a continued processing task: Apple gives it to work
    a person started. If iOS ends the task while the app is in front, the copy goes on.
  - The camera and microphone stop with what uses them: a source is ended with `endSession()`, a
    cancelled start stops itself, and the live camera of a screen recording ends with the recording.
  - Record for This Mac ends when its screen closes. A take a Mac already started goes on, with
    "Recording for <Mac>" and Stop over every other screen. Only the chosen Mac gets preview
    pictures. Free space is no longer told to the Mac (required-reason API E174.1 keeps it on the
    device): the message says 0; no Mac version reads the field.
  - Add Yourself and camera takes follow the microphone switch and say when there is no sound.
  - A take that cannot be added to its project is kept and can be added again. A project being used by
    Add Yourself is not replaced by one that is sent back.
  - Handoff no longer turns Your Devices on by itself; it says how.
- **Alternatives:** Keeping Record for This Mac on in the background (the camera would run unseen).
- **Consequences:** Leaving the Record for This Mac screen means turning it on again.

## ADR-094: A recording of the camera is kept until it is added or deleted

- **Status:** Accepted (2026-12-23), asked for by the owner. Extends ADR-065, ADR-084 and ADR-093; the
  phone's side of desktop ADR-097. The project format is unchanged.
- **Context:** Camera takes and Add Yourself kept a recording that could not be added only while their
  screen was open. Closing it, or the app being ended, lost the recording.
- **Evidence:** `AddYourselfTests` (cut off by a crash, project moved or renamed, deleted on request,
  ended during the countdown).
- **Decision:**
  - Both record into a folder of their own in the project's `.takes/`. `take.json` there is written before
    the first frame and again when the files are closed (`KeptTake`). The folder goes away when the
    recording is in the project, when it is deleted by hand, or when recording never started.
  - The editor lists the oldest one under its top bar with **Add to Video** and **Delete…**.
  - For one that was cut off, lengths come from the files, which are written in one-second pieces. The
    first picture is taken to be at the start, which can be off by one frame.
  - A camera take that loses the camera to a call, or whose sheet goes away, ends and is kept.
  - A project replaced by a sent-back version hands its `.takes/` on (desktop `landing`).
- **Alternatives:** a folder outside the project (would have to follow renames and deletions).
- **Consequences:** a kept recording uses space until it is handled, and is part of the project's folder
  when that is shared as a file, but not when it is copied to a device.

## ADR-095: Zooms, and the picture set into its background

- **Status:** Accepted (2026-12-23), asked for by the owner. The phone's side of desktop ADR-099.
- **Context:** The Mac can zoom in on part of the screen and set the picture into the background. A project
  is edited on either device, so both need the same tools.
- **Evidence:** `ZoomEditsTests`, `TimelineLayoutTests`, `FrameEditsTests`, `MirrorFixtureTests` (fixtures
  written by the Rust types), `rust/sc-mobile/tests/session.rs`, `EditorM5Tests.testZoomInPanAndUndo`.
- **Decision:**
  - A Zoom tool and lane between Draw and Blur, with the Mac's sizes (1.1 to 4 times, 1.8 at first) and
    lengths. A new zoom goes to the next zoom or the end of its clip; where one is already, the editor
    says so.
  - With a zoom selected, dragging the picture moves it under the finger and a pinch changes the size.
    "Across" and "Down" sliders and VoiceOver actions do the same.
  - "Zoom to Clicks" shows only for recordings that kept their clicks (`has_clicks`), which come from a
    computer. A zoom somebody changes is no longer `auto`, so doing it again leaves it alone.
  - Space, corners and shadow are in the Frame panel. All three at zero store nothing, as on the Mac.
  - The picture of a zoomed frame reaches past the preview; what takes touches on it is cut to the
    canvas, so the rest of the editor stays usable.
- **Alternatives:** a rectangle to drag over the whole picture (needs the picture unzoomed while editing;
  the Mac pans as well).
- **Consequences:** no automatic zooms for recordings made on the phone: iOS tells apps nothing about
  touches in other apps.

## ADR-096: Arrows, boxes and highlights

- **Status:** Accepted (2026-12-23), asked for by the owner. The phone's side of desktop ADR-100.
- **Context:** Pointing something out needed text or a camera.
- **Evidence:** `DrawEditsTests`, `DrawingSessionTests`, `MirrorRoundTripTests` (a kind from a later version
  is kept), `EditorM5Tests.testDrawAnArrowRecolorMoveAndUndo`.
- **Decision:**
  - A Draw tool and lane under Text. Choosing a shape and dragging on the preview draws it, for three
    seconds from the playhead or to the end of the clip; a tap draws nothing. The Mac's colors, widths and
    first styles; the last style of each shape is kept while the editor is open.
  - Selected, it moves with a drag, an arrow has a handle at each end and a box one at each corner, 44
    points large. VoiceOver can add one in the middle, move it and move its end.
  - A shape kind this version does not know is listed as "Drawing", can be moved in time and deleted, and is
    written back unchanged.
- **Alternatives:** PencilKit drawings (not something the Mac's renderer or an older version could show).
- **Consequences:** none for projects without drawings.

## ADR-097: New recordings can be captioned by themselves

- **Status:** Accepted (2026-12-23), asked for by the owner. The phone's side of desktop ADR-098. Extends
  ADR-091 (New Recordings).
- **Context:** Captions took a visit to the Captions panel for every recording.
- **Evidence:** `AutoCaptionsTests`, `rust/sc-mobile/tests/captions.rs`.
- **Decision:**
  - "Caption new recordings" names a language, off at first, in Settings and in the Captions panel.
    Choosing a language that is not on the device downloads it from Apple then, and only then. Without its
    model a recording stays without captions and the app says why.
  - Screen, camera and Screen + Camera recordings are captioned, the last once the camera is added or
    refused, because its microphone may be the only sound. Nothing starts while the device records or
    exports.
  - iOS stops an app that is not in front, so recordings wait in a queue that outlives the app. One that
    fails, or was running when the app ended, is tried once more and no further.
  - A recording open in the editor gets its captions as one undo step. One that was captioned before,
    or had them removed, is left alone.
  - Reading the sound runs beside the engine actor (`new_captions_audio` changes no engine state), so the
    editor stays usable. Putting the captions in goes through the actor like every edit.
  - A recording that also goes to another device waits for its captions, so they are in the copy.
- **Alternatives:** iOS's background tasks (time not promised, and speech recognition there is not
  documented).
- **Consequences:** captions of a recording made in another app start when simple-capture is opened.

## ADR-098: Copies through the person's own iCloud Drive

- **Status:** Accepted (2026-12-23), asked for by the owner. The phone's side of desktop ADR-101, which
  replaces PLAN.md M12 and G.8: copies go both ways, and every signed Mac build takes part. Built and
  tested against a stand-in folder; hidden until the app is signed for the container.
- **Context:** Your Devices needs both devices on one network.
- **Evidence:** `rust/sc-mobile/tests/cloud.rs`, `CloudCopiesTests`, `CloudUITests`,
  `AccessibilityAuditUITests.testCloudAudit`. Not yet run against real iCloud.
- **Decision:**
  - The layout, checks, copying and deleting are `sc_core::cloud`, and iCloud itself is
    `sc_av_apple::icloud`, both shared with the Mac. Swift only keeps the switch, names the device and
    shows the list.
  - The Info.plist key `SCCloudContainer` says the app is signed for iCloud. Without it Settings, the
    Library and the privacy text do not mention iCloud. `-scCloud` puts a folder in its place in debug
    builds.
  - Off at first. While it is off the engine is not told where iCloud is, so nothing looks there.
  - "Copy to iCloud" is in a project's menu; iCloud, with Copy Here and Remove, is in the Library's
    ⋯ menu. Removing a copy that is not in this Library asks first.
  - The calls run beside the engine actor, because the first look at iCloud can take seconds.
  - This device's identifier for iCloud is a file left out of backups. A phone restored from another's
    backup would otherwise take the other's copies for its own and delete them.
- **Alternatives:** reading the entitlement at run time (iOS has no public call for it); a tab or a
  toolbar button (the bar is full on iPhone).
- **Consequences:** iOS decides when uploads run. A copy that is being added pauses while the app is
  not in front, and starts over if iOS ends the app.

## ADR-099: Share after saving to Photos

- **Status:** Accepted (2026-12-24), asked for by the owner.
- **Context:** an export saved to Photos was deleted at once, so sending it to someone meant opening
  Photos and finding it. Share was offered only for exports kept in Exports.
- **Evidence:** `ExportSheetModelTests.photosDestinationSaysSavedToPhotos`.
- **Decision:** after "Saved to Photos" the sheet offers Share… with the file it exported, and deletes
  the file when the sheet closes. Copy stays for kept exports only: what is pasted is read from the
  file later, when this one is gone.
- **Alternatives:** keeping every export in Exports (uses space twice); sharing the item in Photos (needs
  permission to read the photo library, and the app only asks to add).
- **Consequences:** the export takes its space twice until the sheet closes.

## ADR-100: "Made with a newer version" is a button on the phone

- **Status:** Accepted (2026-12-24). The phone's side of desktop ADR-103.
- **Context:** the Mac writes the whole sentence in the line under its timeline. On a phone that is three
  lines of the editor, and at the largest text sizes the line had no room and disappeared.
- **Evidence:** `testNewerProjectNoticeAudit`, which failed on the sentence and also looks at the largest
  text size.
- **Decision:** the line is a button, "Made with a newer version", that opens the sentence in an alert. The
  export sheet, which scrolls, has the whole sentence.
- **Alternatives:** the sentence with a line limit (hides which feature is missing); an alert each time the
  project opens (in the way of somebody who already knows).
- **Consequences:** which feature it is takes a tap in the editor.

## ADR-101: Hold a frame, voice-over, and even loudness and less noise on the phone

- **Status:** Accepted (2026-12-24), asked for by the owner. The phone's side of desktop ADR-105 to
  ADR-107.
- **Context:** the edits, the sound treatment and the file format are the engine's. What the phone had
  to decide is where they go on a small screen and how it records a voice.
- **Evidence:** `testHoldAFrameAndRecordAVoiceOver`, `aVoiceOverRecordsOnlyTheMicrophone`,
  `aBoxOverAHeldFrameIsOneBarAndKeepsItsRecordingSpan`, `voiceOversMoveTrimSplitAndDelete`, and
  `a_voice_over_goes_on_its_own_lane_and_its_voice_can_be_evened_out` in `session.rs`.
- **Decision:** Hold is in the tool strip (H on a keyboard); the held clip is selected, its right edge
  sets its length, and Clip has a stepper. Record Voice… is in Audio and uses the camera take's recorder
  with the microphone alone, so the countdown, Restart, Discard and the recording kept after a crash
  (ADR-094) are the same code. Its file starts when the timeline starts, so nothing has to be lined up
  afterwards. The voice lane shows in the tall timeline when there is a voice-over, and in the compact one
  while Audio or a voice-over is selected. The two switches are at the end of Audio.
- **Alternatives:** a recorder of its own for the voice (the same states twice); a Voice tool in the strip
  (a tool that is empty until something is recorded).
- **Consequences:** `add_take`'s kept-take note has a third kind, `voice`; a version without it finds no
  usable take in the folder and clears it away, which matters only to somebody who goes back a version
  with a recording that was never added.

## ADR-102: A script beside the camera

- **Status:** Accepted (2026-12-24), asked for by the owner (a teleprompter).
- **Context:** people who talk to the camera from notes look away from it. The Mac has speaker notes
  (desktop ADR-108).
- **Evidence:** `ScriptTests`, `RecordFlowTests.testTheScriptScrollsWhileRecording`.
- **Decision:** a button on the camera screen shows the script right under the top bar, as near the lens as
  the screen allows, and the same panel can be shown in the editor's camera take and voice-over recorder. It
  scrolls steadily, by the Mac's rule (`rollTo`), while the recording runs, and stops when it pauses. A tap
  stops it and a drag moves it. Size and speed are the person's own, so the text does not follow the system's
  text size. One script, kept in a file on this device; it is not part of a project. The recording is made
  from the camera's frames, so nothing on the screen can be in it.
- **Alternatives:** scrolling that follows the voice (what other apps get the most complaints about, and it
  needs speech recognition running during the recording); the text over the whole picture (hides it); one
  script per project (there is no project before the recording).
- **Consequences:** the script does not travel between devices.

## ADR-103: A trial of iOS 27's own screen recording, in the Lab

- **Status:** Accepted (2026-12-24), asked for by the owner. The trial has not been run: it needs an iPhone
  and the owner's background mode (below).
- **Context:** the app records the screen with a ReplayKit broadcast extension, which the iOS 27 SDK marks
  "No longer supported" (deprecated, still working). Its replacement is ScreenCaptureKit, new on iOS 27.
  Changing over is only worth it if pictures and sound keep coming while the person uses other apps.
- **Evidence:** the iOS 27.2 SDK headers and Apple's sample "Capturing screen content on iOS": the person
  chooses in Apple's own picker, which has a microphone switch; the stream needs the background modes
  `screen-capture` and `audio`; there is no camera overlay for a recording of the whole screen; the app is
  handed the frames itself, so the extension's memory limit does not apply. The simulator's SDK has no
  ScreenCaptureKit. `LabCriteriaTests.screenCaptureCriteria`; a debug build for a device compiles and links
  the framework weakly, so iOS 26 still starts the app.
- **Decision:** a debug Lab test, "Screen (iOS 27)", records for two minutes while the person uses other
  apps and passes only if pictures of other apps arrive, the sound never stops for more than half a second,
  the microphone is there throughout, and picture times are on the host clock, which the app's recordings
  are lined up by. It writes numbers, never pictures. Recording keeps using the broadcast extension.
- **Alternatives:** changing over now (nothing shows yet that it survives in the background, and there are
  developers' reports that it stalls and that App Store Connect refuses the background mode); waiting
  (Apple has not said how long the old way lasts).
- **Consequences:** `screen-capture` in `UIBackgroundModes` is a capability, so the owner adds it; without
  it the test says so and fails. Whether App Store Connect accepts it only an upload can tell.

## ADR-104: Markers, earlier versions, saved frames and the screen above the camera on the phone

- **Status:** Accepted (2026-12-24), asked for by the owner. The phone's side of desktop ADR-110 to ADR-112 and
  ADR-115.
- **Context:** the edits and the file format are the engine's. What the phone had to decide is where they go on a
  small screen.
- **Evidence:** `PolishUITests`, `PolishEngineTests`, `testEditorAndEveryPanelAudit` (with the two new panels).
- **Decision:** Markers and Versions are tools at the end of the strip. Save Frame is a button beside Mark Out, and
  shows the picture in a sheet with Save to Photos and Share, because a phone has no folder to put it in. A new
  marker's name has the keyboard at once. "Screen Above Camera" is in Frame and shows only for a tall frame; Camera
  then keeps the controls that still do something. The export sheet offers the marked part only when one is marked,
  and starts on the whole video.
- **Alternatives:** chapters in the export sheet (they are text to paste somewhere else, wanted after the export is
  uploaded); saving the frame to Photos at once (asks for Photos access before the person sees what they saved).
- **Consequences:** the strip has twelve tools and scrolls further. M and F are taken on a keyboard, as on the Mac.

## ADR-105: Find Text to Hide runs on the phone

- **Status:** Accepted (2026-12-24), asked for by the owner. The phone's side of desktop ADR-113.
- **Context:** the search reads many frames of the recording with Apple's text recognition, which takes a while, and
  the engine actor does one thing at a time.
- **Evidence:** `SensitiveSearchTests`, `testAnEarlierVersionComesBackAndFindTextLooks`, the engine's own tests.
- **Decision:** it is a button in Blur. It runs beside the actor, so the editor stays usable, and closing the panel
  stops it. Nothing is hidden until the person says so, and hiding them all is one undo step. The panel always says
  that something may be missing.
- **Alternatives:** hiding what it finds at once (it can be wrong both ways); a tool of its own (it makes blur boxes).
- **Consequences:** nothing leaves the device. What it found is not kept: leaving the panel means looking again.

## ADR-106: Which copy is newer

- **Status:** Accepted (2026-12-24), asked for by the owner. The phone's side of desktop ADR-114.
- **Context:** with copies on several devices, nobody can tell from a title which one has the latest changes.
- **Evidence:** `HandoffTests`, `anotherDevicesCopyIsComparedWithTheOneHere`,
  `theListSaysWhenAProjectWasLastChanged`, `testANewerCopyOnTheOtherDeviceIsOffered`.
- **Decision:** the phone sends when a project was last changed in its project list and in Handoff, both as optional
  additions, and says what the difference is under each project on another device and in iCloud, in the Mac's words.
  A project continued from a device with later changes opens here with a line offering to copy that version; it comes
  as a project of its own, so nothing here is replaced. After a save, the phone reads the time again before it
  advertises it.
- **Alternatives:** a question before the editor opens (in the way when the person just wants to go on).
- **Consequences:** with a device on an earlier version nothing is said, because it doesn't send the time. The Mac
  and the phone each still have to be asked; nothing is copied by itself.

## ADR-107: Duplicate a project

- **Status:** Accepted (2026-12-24), asked for by the owner. The phone's side of desktop ADR-115.
- **Context:** people try another cut without losing the first one.
- **Evidence:** `aDuplicateIsAProjectOfItsOwn`, `testDuplicateMakesAnotherProject`.
- **Decision:** Duplicate is after Rename in a project's menu and in its VoiceOver actions. The copy has its own id, so
  it is a different project to every other device.
- **Alternatives:** Duplicate in the editor (the editor would have to change projects under the person).
- **Consequences:** none for older versions; it is an ordinary project.

## ADR-108: A continued project never interrupts, and typed names are kept

- **Status:** Accepted (2026-12-24). From the review of ADR-104 to ADR-107; the phone's side of desktop ADR-118.
- **Context:** a project copied through Handoff opened whenever the copy ended, even over a recording. The offer of a
  later copy went away when copying failed, and stayed after its editor closed.
- **Evidence:** `aProjectThatTookAWhileOpensOnlyWhereItWasAskedFor`,
  `the_nearest_copy_opens_for_a_project_open_on_another_device`,
  `testAMarkersNameIsKeptWhenTheEditorCloses`; the engine's `it_goes_on_after_the_decoder_was_taken_away`.
- **Decision:** a continued project opens only on the screen it was asked for on, with nothing over it; otherwise the
  usual notice offers it. The offer stays until the copy is here, and goes when its editor closes. After the copy with
  the same last change, Handoff picks one taken from that version, as the Mac does. A marker's name being typed is
  saved when the panel or the editor closes. A new search for text ends the one before instead of refusing.
- **Alternatives:** asking before each copy (the person already asked by continuing).
- **Consequences:** someone who moved on while a project was copied opens it from the notice.

## ADR-109: A recording is never lost, and nothing opens over work

- **Status:** Accepted (2026-12-25). From a review of the whole app.
- **Context:** a screen recording could be lost when a file couldn't be written or an import failed. Handoff, a
  Spotlight result, an arriving file and ⌘L each decided for themselves whether they could take the screen, and some
  took it from a recording, a take or an export.
- **Evidence:** `BroadcastTests`, `AppRouterTests`, `ImportModelTests`, `RecordModelTests`; most of the fixes were
  undone once to see their tests fail. Not among them: ending the broadcast when the picture can't be written, and
  the camera without 1080p.
- **Decision:**
  - **One busy flag.** The router's `occupied` is set by the Record screen from the countdown on and by the editor
    while a take or Export is up. While it is set, projects, Spotlight results and arrivals wait as a notice, ⌘L is
    off, and new recordings are neither sent nor captioned by themselves.
  - **A screen recording whose picture can't be written ends with a message.** What was written up to the last second is
    in its manifest and is imported.
  - **Screen recordings are copied into the Library, not moved.** The broadcast's own files go only when the project
    is there. The screen stays on meanwhile.
  - **Only a recording iOS can't open is unreadable.** Any other failure is tried again: the one that failed longest
    ago first, after one minute, then two, four, eight and ten, and at once when the app comes back to the screen. An import
    that stops because the app left the screen doesn't count as failed.
  - **Each screen recording keeps its own camera** until it is imported or deleted, so a second try has it too.
  - **A camera without 1080p** records with the best it has, at its real frame rate.
- **Alternatives:** trying a failed import again at once (it would convert the same recording over and over).
- **Consequences:** a screen recording needs its space twice while it is imported.

## ADR-110: What the phone takes from the engine of desktop ADR-119

- **Status:** Accepted (2026-12-25). The phone's side of desktop ADR-119.
- **Context:** the engine's SCLink and `sc_core` now have what the phone had its own copies of, and a take can no
  longer end up in a project that wasn't saved.
- **Evidence:** `what_was_recorded_stays_where_it_is_when_the_project_cannot_be_saved`,
  `the_nearest_copy_opens_for_a_project_open_on_another_device`, `library_land_back`'s tests,
  `LibraryProjectProviderTests`, `PhoneLinkReceiverTests`, `DeviceLinksTests`, `LinkServiceLoopbackTests`.
- **Decision:**
  - **A camera take or voice-over is in the project or where it was recorded.** The project is saved with the
    files, so a full disk leaves both as they were, and the take can be added again.
  - **The hash cache, the file scan and the free-space check are SCLink's.** `hashes.json` keeps its format, so nothing
    is hashed again after an update.
  - **A project that arrives isn't read a second time:** the link says which version it checked.
  - **The engine picks the copy Handoff opens,** the same way for the Mac and the phone.
  - **The Library is listed once per copy, not once per file.** A project is looked up again when its `project.json`
    changed or moved; whether it is in use is asked every time. A poster is read again when it is drawn again.
  - **`cap_arm`'s title is ignored.** No Mac has sent one. A message that has it is still accepted.
- **Alternatives:** `PeerStore.serverKeys(of:)` for the keys a Mac may connect with: the phone keeps its pair keys in the
  Keychain and also knows Macs paired one way, which `Peer` can't say, so it would be more code.
- **Consequences:** message bytes and the project format did not change; older Macs, iPhones and iPads see no
  difference.

## ADR-111: Pictures, music, transitions, joining and separate files on the phone

- **Status:** Accepted (2026-12-26). The phone's side of desktop ADR-121 to ADR-125.
- **Context:** the owner asked for the same additions in both apps. What they do is decided in the desktop's ADRs and done
  by the engine, so a project looks and sounds the same; this is where the phone differs.
- **Evidence:** `EditorAdditionsUITests`, `PicturesTransitionsJoinTests`, `SeparateExportWriterTests`,
  `ExportSheetUITests.testSeparateFilesGoToFilesAsAFolder`, and `session.rs` in `rust/sc-mobile`.
- **Decision:**
  - **Pictures** come from the system's photo picker or Files, so no Photos permission is asked for. A HEIC or a very large
    photo is converted and made smaller as a background picture is. They are moved, pinched and turned on the preview by
    the same code as text. P adds one from a keyboard, as on the desktop.
  - **Music** is in the Audio panel, from Files only: songs in the Music app are protected and can't be read. AVFoundation
    decodes the file, so there is no FFmpeg.
  - **Transitions and Fades** is a panel of its own, for the selected clip or the cut nearest to the playhead.
  - **Join** is a sheet with the Library's other recordings. Adding a picture, music or a recording pauses playback, happens
    one at a time and ends when the project is closed.
  - **Separate files** are written one after another with the phone's own encoder, the sounds by the engine. They go to
    Files as a folder: Photos can't hold a WAV or keep the files together, and Exports sends single videos.
  - A panel opens by itself for what was just added.
- **Alternatives:** saving the screen and the camera to Photos and the sounds to Files (two places for one export);
  several encoders at once (an iPhone gets warm and slows down).
- **Consequences:** an older version of this app never existed outside of tests; a Mac with 0.1 leaves out what it doesn't
  know and keeps it.

## ADR-112: An editor key makes one edit per press

- **Status:** Accepted (2026-12-26).
- **Context:** `testTextKeysAndTypingInAField` failed once on iPad: T added two texts. The menu commands are SwiftUI's,
  and UIKit repeats a command 0.4 s after its key went down unless it has seen the key come up. When the app is busy that
  long, as while a panel opens, it can come to the repeat before the key-up, so a tap counts as a hold. It has been so
  since the keys were added (M8.2). SwiftUI has no way to turn the repeat off for a command.
- **Evidence:** the simulator's log and call stacks (the second call came from UIKit's repeat timer, 426 ms after the
  first); `aHeldKeyIsOnePress`, `onlyMovingAndZoomingRepeat`; the counts in `docs/STATUS.md` SR.39.
- **Decision:** `KeyPressWatcher` follows the window's key presses with a gesture recognizer that takes no part in them.
  `EditorKeyRouting.run` lets a command act once a press. Only moving the playhead and zooming the timeline repeat while
  the key is held.
- **Alternatives:** ignoring a second call soon after the first (someone who presses ⌘V twice quickly means it);
  `allowsAutomaticRepeat` on the menu's own `UIKeyCommand`s (SwiftUI makes them and gives no access).
- **Consequences:** holding ⌘Z or ⌘V on the phone does it once; on the desktop it repeats. The recognizer has to list the
  press types it wants, and UIKit's number for a key (2000 + its HID usage) is not documented. If that changed, keys would
  repeat as before, and `testASlowAppDoesNotRepeatAnEditKey` would fail because no press is seen.

## ADR-113: Recording with the camera in clips

- **Status:** Accepted (2026-12-26). The owner asked for what TikTok, Reels and Shorts offer for recording: zoom, focus,
  exposure, flash, steadying, several clips with "delete the last clip", a length limit, slow and fast recording, and an
  outline to line up the next shot.
- **Context:** a take was one piece from Record to Stop. Pausing left no trace on the timeline.
- **Evidence:** `TakeClipsTests`, `RecorderClipsTests`, `RecordClipsTests` (the last test through the real engine),
  `RecordCameraUITests`, and `a_take_recorded_in_clips_keeps_the_chosen_ones_at_their_speeds` in
  `rust/sc-mobile/tests/assemble.rs`. The synthetic camera zooms and focuses only in name: what the picture does on an
  iPhone is `docs/MANUAL_TEST.md` RC1 to RC9.
- **Decision:**
  - **A clip is a clip of the timeline.** Every pause ends one. `recording_finish` gets `clips` (start, end, speed) and
    the engine makes the timeline from them, so a deleted clip and a chosen speed are edits: the files keep everything
    that was recorded, and dragging a clip's edge brings it back. A take of one clip at normal speed says nothing and is
    saved as before.
  - **A crash brings back the whole take,** deleted clips included. What was chosen is only in memory until Stop.
  - **Slow clips are captured at more frames a second** where the camera can: 60 for half speed, up to 120 for 0.3x, with
    one camera. With two cameras the rate stays, because the phone can't run both faster.
  - **At the limit the take pauses** and says so. Stop opens the editor; deleting the last clip makes room again. It is
    the length of the finished video, so five seconds at half speed count as ten.
  - **The picture's own time decides.** A strongly steadied camera hands frames over most of a second late, so sound from
    before the first frame waits for it, and a frame from before Record was pressed doesn't start the take.
  - **The back camera by itself is the virtual one** with all its lenses, so zooming changes lenses by itself and 0.5x is
    offered. The numbers are the ones of the Camera app. With both cameras, the main lens is used.
  - **A tap focuses there until the scene changes;** touching and holding keeps focus and exposure until it is let go.
    The sun beside the mark makes the picture up to two stops brighter or darker.
  - **The front camera has no flash,** so the screen lights the face: full brightness and a white frame.
  - **Steadying** is Off, Standard or Strong. Two cameras can't be steadied strongly; the choice is kept for when they can.
  - The tools are a column at the leading edge, for a thumb, with the zoom above the record button. VoiceOver has actions
    on the preview for all gestures.
  - **Sideways, a phone has the take buttons at the side,** because the two rows above them left no height for the rest.
    **At accessibility text sizes the source and the cameras are menus.** As columns they filled the screen and pushed
    Record off it, so nothing could be recorded. The time is one line there, with the symbol for the word.
  - **Changing the camera kept the countdown at 3.** It now stays what Settings says.
- **Alternatives:** deleting clips from the files (a rewrite of every track, and no way back); stopping by itself at the
  limit (it would leave the screen when the last clip needs another try); the Camera Control button (it can't be tried
  without the device).
- **Consequences:** pausing makes separate clips on the phone as it does on the Mac. Older versions open such a take as a
  video with cuts.

## ADR-114: Crop, filters, speed curves, green screen, movement, stickers and covers on the phone

- **Status:** Accepted (2026-12-26). The phone's side of desktop ADR-120 and ADR-126 to ADR-134.
- **Context:** the owner asked for the same editing in both apps. The engine draws and plays all of it, so this is where
  the phone differs.
- **Evidence:** `EditorEffectsUITests`, `EffectMathTests`, `ExportSheetUITests`, the fixtures in
  `rust/sc-mobile/tests/fixtures/` and `rust/sc-mobile/tests/session.rs`.
- **Decision:**
  - **The sections are the same rows everywhere:** Crop and Turn, Filters and Colour, Speed Curve and Green Screen are in
    the Clip panel, and Crop, Filters and Green Screen again for the camera, a picture and a video over the video.
  - **People are found by Vision** (`sc-av-apple`), quickly while playing and at its best for an export. Where the device
    can't, the choice isn't offered and the panel says that a wall of one colour works.
  - **A video over the video** comes from the photo picker or Files and is converted as an import is.
  - **Emoji are drawn with the system's font,** so they look like the phone's own.
  - **An export shortcut changes the export, not the project:** the sheet says when the shapes differ, and Change the
    Project Too switches the editor's frame, so captions and pictures can be placed for it.
  - **The Crop panel opens at full height.** It shows its own picture, and in a small panel a swipe meant to scroll would
    move the crop. A panel at full height has its own Undo, because it covers the editor's.
  - **Sliders have no ticks.** iOS 26 draws one for every step, which made a grey line under each slider. Those that go
    both ways from 0, like Brightness and Straighten, are filled from 0.
- **Alternatives:** Core Image for filters (it would not look like the Mac); a panel for each effect (twelve more buttons in
  the tool strip).
- **Consequences:** a project looks and sounds the same on every device with 0.2.0 or this version.

## ADR-115: A preview layer gets its own copy of a frame

- **Status:** Accepted (2026-12-27).
- **Context:** the synthetic camera's frames went to an `AVSampleBufferDisplayLayer` and to the encoder as one buffer. The
  live camera beside a screen recording does the same with real frames.
- **Evidence:** on an iPhone simulator every take started sideways ended the app within about a second, inside Apple's HEVC
  encoder, which was reading the buffer's attachments while the layer's own thread was changing them. The same sizes and
  buffers through the encoder without a layer never failed. With copies, six runs of six pass (`testEverythingFits`,
  `testEverythingFitsAtTheLargestText`), and `aCopyShowsTheSamePictureFromItsOwnBuffer` covers the copy.
- **Decision:** both previews enqueue `SampleBuffers.copy`; the encoder gets the original. The main camera preview is
  Apple's own (`AVCaptureVideoPreviewLayer`) and is not affected.
- **Alternatives:** copying for the encoder (every frame of the recording would pay, not only the previews); another size for
  the synthetic camera (hides it).
- **Consequences:** one copy of a frame for each one shown. It is not known whether a real device can fail this way.

## ADR-116: Text to speech on the phone

- **Status:** Accepted (2026-12-27). The phone's side of desktop ADR-135. The owner approved the voice and the library that
  runs it on 2026-12-27.
- **Context:** the owner asked for the same text to speech on iPhone and iPad. The words, the voice, the timing and the
  project format are the engine's (`crates/voice`, `sc_core::speech`), so this is where the phone differs.
- **Evidence:** `rust/sc-mobile/tests/speech.rs`, `SpeechEngineTests` (the real voice in the simulator), `SpeechUITests`.
- **Decision:**
  - **The same actions as the Mac** (`speech_voices` to `speech_uncaption`), sent through `EditorSession.call`. A sentence
    to listen to comes back as a file in the app's temporary folder, because there is no `sc:` protocol here.
  - **The library is built from the engine's pinned sources** by `scripts/voice.sh`, for the simulator, the device and the
    Mac that runs the host tests, and kept in `engine/third_party/out`. It is built again when `engine/third_party/voice`
    changes. An app can't be built without it.
  - **The voices are a folder in the app** (`voice`, like `fonts`). Nothing is downloaded, by the app or later.
  - **The voice's memory is let go early:** when the sheet closes, when the editor closes, when the app leaves the
    foreground and at a memory warning. Opening it again takes under a second.
  - **The sheet is the Mac's** with the phone's controls. The text field comes first; a sentence that plays is named above
    Listen, so it can be followed with the keyboard away.
  - **Captions from the text** are in the Captions panel too. They need no recognition, so they work in the simulator and
    where Apple's speech model isn't installed. Made with the speech, they are one step to undo with it, as on the Mac.
  - **The panel that was open comes back** when the sheet closes, so the new sentences' words are there to be placed.
- **Alternatives:** `AVSpeechSynthesizer` (Apple's terms don't allow its voices in published videos, and a project would
  sound different on each device); downloading the voice at first use (the app has no network code, by rule); Core ML
  (another copy of the model, and another sound than the Mac's).
- **Consequences:** the app is about 115 MB larger. A project with speech from any device can be changed on any other with
  this version.
