# Ported from the desktop repo

One row per file ported into `rust/sc-mobile` or the Swift mirrors (docs/PLAN.md D.3 step 4).

| Engine path | Engine SHA it matches | Ported to |
|---|---|---|
| `app/src/editor.rs` | c994776 | `rust/sc-mobile/src/editor.rs` (`Core` → `Engine`; `rect`, `pick_color`, `export`, window code removed; `EditorSession` handle, layer and active gate added) |
| `app/src/editor_render.rs` | c994776 | `rust/sc-mobile/src/editor_render.rs` (native surface only; layer handshake and active gate on the session Condvar) |
| `app/src/editor_media.rs` | c994776 | `rust/sc-mobile/src/editor_media.rs` (emit and decoder calls changed; thumbnail renders wait for the active gate) |
| `app/src/library.rs` | c994776 | `rust/sc-mobile/src/library.rs` (verbatim) |
| `app/src/exports.rs` | c994776 | `rust/sc-mobile/src/exports.rs` (store, options, estimate, presets; folder bookmarks and file actions dropped; phone format whitelist) |
| `app/src/dto.rs` | c994776 | `rust/sc-mobile/src/dto.rs` (`export_state`, `export_progress`, `recovery` only) |
| `app/src/stage.rs` | c994776 | `rust/sc-mobile/src/stage.rs` (`fit` and its test only) |
| `app/src/sink.rs` | c994776 | `rust/sc-mobile/src/sink.rs` (native arm only) |
| `app/src/core.rs` | c994776 | `rust/sc-mobile/src/engine.rs` (`rename_recording`, `move_folder_to_title`, `renamed` as `title_changed`, `on_export_state` as `on_export_end`, `emit`, the launch recovery scan) |
| `app/src/commands.rs` | c994776 | `rust/sc-mobile/src/engine.rs` (`arg`, `opt_arg`) |
| `app/src/settings.rs` | c994776 | `rust/sc-mobile/src/engine.rs` (`default_camera_key`) |
| `app/src/about.rs` | c994776 | `rust/sc-mobile/src/engine.rs` (`library`, `library_item`, `library_rename`, `library_trash` in `Engine::app`) |
| `app/src/protocol.rs` | c994776 | `rust/sc-mobile/src/engine.rs` (`poster` as an `app` action returning the PNG path) |
