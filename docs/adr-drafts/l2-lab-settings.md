## ADR-XXX: Settings storage keys, resolution, and the generated licence list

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
