## ADR-XXX: Names of the Rust-written JSON fixtures Swift checks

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
