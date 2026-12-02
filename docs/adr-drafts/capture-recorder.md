## ADR-XXX: Recorder, clock edges and camera source choices the plan leaves open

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
