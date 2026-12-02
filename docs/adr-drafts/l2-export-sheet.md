## ADR-XXX: What the phone's export sheet offers, and how it hands the file over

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
