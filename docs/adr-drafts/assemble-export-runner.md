## ADR-XXX: Export runner details the plan leaves open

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
