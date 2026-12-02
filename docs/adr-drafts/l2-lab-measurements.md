## ADR-XXX: How the Lab measures the audio clock, export, decode and two cameras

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
