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
