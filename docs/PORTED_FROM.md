# Ported from the desktop repo

One row per file ported into `rust/sc-mobile` or the Swift mirrors (docs/PLAN.md D.3 step 4).

| Engine path | Engine SHA it matches | Ported to |
|---|---|---|
| `app/src/editor.rs` | 9cd4e70 | `rust/sc-mobile/src/editor.rs` (`Core` → `Engine`; `rect`, `pick_color`, `export`, window code removed; `EditorSession` handle, layer and active gate added; `missing_files_error` refuses missing track files) |
| `app/src/editor_render.rs` | 9cd4e70 | `rust/sc-mobile/src/editor_render.rs` (native surface only; layer handshake and active gate on the session Condvar) |
| `app/src/editor_media.rs` | 9cd4e70 | `rust/sc-mobile/src/editor_media.rs` (emit and decoder calls changed; thumbnail renders wait for the active gate) |
| `app/src/library.rs` | 9cd4e70 | `rust/sc-mobile/src/library.rs` (verbatim, plus the phone's `on_mac` marker and `poster`; unreadable folders listed, `.sc-incoming` skipped) |
| `app/src/exports.rs` | 9cd4e70 | `rust/sc-mobile/src/exports.rs` (store, options, estimate, presets; folder bookmarks and file actions dropped; phone format whitelist) |
| `app/src/dto.rs` | 9cd4e70 | `rust/sc-mobile/src/dto.rs` (`export_state`, `export_progress`, `recovery` only) |
| `app/src/stage.rs` | 9cd4e70 | `rust/sc-mobile/src/stage.rs` (`fit` and its test only) |
| `app/src/sink.rs` | 9cd4e70 | `rust/sc-mobile/src/sink.rs` (native arm only) |
| `app/src/core.rs` | 9cd4e70 | `rust/sc-mobile/src/engine.rs` (`rename_recording`, `move_folder_to_title`, `renamed` as `title_changed`, `on_export_state` as `on_export_end`, `emit`, the launch recovery scan) |
| `app/src/commands.rs` | 9cd4e70 | `rust/sc-mobile/src/engine.rs` (`arg`, `opt_arg`) |
| `app/src/settings.rs` | 9cd4e70 | `rust/sc-mobile/src/engine.rs` (`default_camera_key`) |
| `app/src/about.rs` | 9cd4e70 | `rust/sc-mobile/src/engine.rs` (`library`, `library_item`, `library_rename`, `library_trash` in `Engine::app`; `library_dir` lets an unreadable folder be deleted) |
| `app/src/protocol.rs` | 9cd4e70 | `rust/sc-mobile/src/engine.rs` (`poster` as an `app` action returning the PNG path) |

Not ported (Mac-only): desktop D5.1's "Add from folder…" (`library_import` in `app/src/about.rs`,
`app/src/import.rs`, the `.sc-incoming` sweep in `app/src/core.rs`, `importFolder` and
`addFromFolder` in `ui/src/lib/appinfo.ts`). The phone brings projects in through Import and the
device link; it only keeps `.sc-incoming` out of the Library list.

The phone side of desktop ADR-074 (exports and push, both ways) and ADR-076 (every device copies
with every other) uses SimpleCaptureKit at 9cd4e70 directly (`ExportProvider`, `LinkReceiver`, `StagingInbox` through `LinkServer`); nothing was
ported (cacb958's `app/src/about.rs` `library_share`/`share_file` and `document::import_package` are the
Mac's share sheet and `.sc` opening, done natively on the phone (ADR-062); f924ee6's `app/src/core.rs`, `protocol.rs` and `Desktop::choose_video` changes are the Mac
link and need nothing on the phone). `library_land` (ADR-059) is phone-only: the Mac lands pulls with `app/src/import.rs`.
