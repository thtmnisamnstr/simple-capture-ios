# Ported from the desktop repo

One row per file ported into `rust/sc-mobile` or the Swift mirrors (docs/PLAN.md D.3 step 4).

| Engine path | Engine SHA it matches | Ported to |
|---|---|---|
| `app/src/editor.rs` | 8343675 | `rust/sc-mobile/src/editor.rs` (`Core` → `Engine`; `rect`, `pick_color`, `export`, window code removed; `EditorSession` handle, layer and active gate added; `missing_files_error` refuses missing track files) |
| `app/src/editor_render.rs` | 9aacc43 | `rust/sc-mobile/src/editor_render.rs` (native surface only; layer handshake and active gate on the session Condvar) |
| `app/src/editor_media.rs` | 8343675 | `rust/sc-mobile/src/editor_media.rs` (emit and decoder calls changed; thumbnail renders wait for the active gate; camera-take thumbnails and waveforms ported 2026-12-04, ADR-066) |
| `app/src/editor_take.rs` | d25cc84 | `rust/sc-mobile/src/editor.rs` `join_recorded` (its `take_join`: the files, the project and the undo step at once, under the save lock) and `rust/sc-mobile/src/assemble.rs` `new_take` (ADR-065: the take arrives as recorded files, not a running recorder) |
| `app/src/captions.rs` | a685c14 | Shared, nothing ported (desktop ADR-090): the track choice, cache, caption items, one-step apply and remove and `status` are `sc_core::captions`, the WAV is `sc_decode::speech::write_wav`. `rust/sc-mobile/src/captions.rs` keeps only the `captions_*` editor actions the phone's Speech-framework glue calls (and deleting the WAV once a transcript arrives) |
| `crates/export/src/encode.rs` | a685c14 | Shared, nothing ported (desktop ADR-090): `rust/sc-mobile/src/export_run.rs` `video_bitrate` is `sc_export::target_kbps` × 1000 (whole kbps since then, under 0.5 kbps different); the phone's writers stay |
| `app/src/library.rs` | a685c14 | Shared, nothing ported (desktop ADR-090): `sc_core::library` (unreadable folders listed, `.sc-incoming` skipped) and `sc_export::poster`. `rust/sc-mobile/src/library.rs` keeps the phone's `on_mac` (`ON_MAC_MARKER`, put in `ProjectSummary::extra`), `compose_still` (ADR-084) and `free_folder_name` for Recently Deleted |
| `app/src/exports.rs` | a685c14 | Shared, nothing ported (desktop ADR-090): `sc_export::store` (store, presets, `availability`, `options`, `estimate`; unknown `export.json` keys kept). `rust/sc-mobile/src/exports.rs` keeps `PHONE_FORMATS`, `phone_format_ok` and the action dispatch |
| `app/src/dto.rs` | a685c14 | Shared, nothing ported (desktop ADR-090): `sc_export::dto::{export_state, export_progress}` and `sc_record::recovery::report_json`; `rust/sc-mobile/src/dto.rs` deleted |
| `app/src/stage.rs` | a685c14 | Shared, nothing ported (desktop ADR-090): `sc_geometry::even_fit`; `rust/sc-mobile/src/stage.rs` deleted |
| `app/src/sink.rs` | 8343675 | `rust/sc-mobile/src/sink.rs` (native arm only; `show` stays the phone's, desktop ADR-090) |
| `app/src/core.rs` | 8343675 | `rust/sc-mobile/src/engine.rs` (`rename_recording`, `move_folder_to_title`, `renamed` as `title_changed`, `on_export_state` as `on_export_end`, `emit`, the launch recovery scan) |
| `app/src/commands.rs` | 8343675 | `rust/sc-mobile/src/engine.rs` (`arg`, `opt_arg`) |
| `app/src/settings.rs` | 8343675 | `rust/sc-mobile/src/engine.rs` (`default_camera_key`) |
| `app/src/about.rs` | 8343675 | `rust/sc-mobile/src/engine.rs` (`library`, `library_item`, `library_rename`, `library_trash` in `Engine::app`; `library_dir` lets an unreadable folder be deleted) |
| `app/src/protocol.rs` | 8343675 | `rust/sc-mobile/src/engine.rs` (`poster` as an `app` action returning the PNG path; the picture is the shared `sc_export::poster::poster` since a685c14) |

Not ported (Mac-only): desktop D5.1's "Add from folder…" (`library_import` in `app/src/about.rs`,
`app/src/import.rs`, the `.sc-incoming` sweep in `app/src/core.rs`, `importFolder` and
`addFromFolder` in `ui/src/lib/appinfo.ts`). The phone brings projects in through Import and the
device link; the shared `sc_core::library::list` keeps `.sc-incoming` out of the Library list.

The phone side of desktop ADR-074 (exports and push, both ways) and ADR-076 (every device copies
with every other) uses SimpleCaptureKit at 8343675 directly (`ExportProvider`, `LinkReceiver`, `StagingInbox` through `LinkServer`); nothing was
ported (cacb958's `app/src/about.rs` `library_share`/`share_file` and `document::import_package` are the
Mac's share sheet and `.sc` opening, done natively on the phone (ADR-062); f924ee6's `app/src/core.rs`, `protocol.rs` and `Desktop::choose_video` changes are the Mac
link and need nothing on the phone). `library_land` (ADR-059) calls the shared `sc_core::landing::land` (desktop ADR-084, a83bff9), the same rule the Mac's `app/src/import.rs` uses; nothing is ported.

8343675 (desktop ADR-080, camera takes): ported into `rust/sc-mobile/src/editor.rs` (`Limits::for_project`,
`take` in the editor's track list, `&Limits` everywhere), `editor_render.rs` (`set_project` before
`set_doc`, so a take added in the editor is drawn) and `captions.rs` (`&Limits`); the phone's own
`add_take` follows the Mac's `editor_take.rs` `finish_take`. Not ported yet: `editor_media.rs`'s take
thumbnails and waveforms (`k-<take>…`, `peaks-take-…`): the phone draws take clips without them
(ADR-065).

53c165e (desktop ADR-086 D5 #37, D6 #40, D7 #41: clock fit, capture manifest and merge, the capture
protocol in SCLink, recorder hooks): nothing ported. The phone uses SCLink's `CaptureProvider`,
`cap_*` messages and timed pings directly (ADR-071); `app/src/dto.rs`'s new `RecordRequest`
fields and `ui/src/lib/types.ts`'s `phone_camera`/`phone_mic` are the Mac recorder's. The
`capture_v1.json` fixture copied in ADR-070 matches the engine's byte for byte.

a685c14 (desktop ADR-090, #48): the phone's copies of `app/src/captions.rs` (all but recognition),
`app/src/library.rs`, `app/src/exports.rs`, `app/src/dto.rs`, `app/src/stage.rs` and the bitrate
target of `crates/export/src/encode.rs` are replaced by the shared crate code (rows above). The
phone's `wav_header`, `INCOMING`, `dto.rs` and `stage.rs` are gone; a cached transcript is now
version-checked before it is applied, as on the Mac. fc00b4e (desktop ADR-091, #47): the phone
builds against the new SCLink and ignores `LinkServerEvent.transferProgress`/`transferEnded` for
now (no served-progress UI and no `PushHashes` from `LinkHashCache` yet).

fc12414 (desktop ADR-091 #47, #52, #54; iOS ADR-085): the phone uses SCLink's pair keys,
`ServedTransfer`/`TransferRate` and `PushHashes` directly; nothing ported. `f71c8b9`'s
`app/src/editor.rs` change is ported into `rust/sc-mobile/src/editor.rs` (`silences` defaults
from `sc_core::silence::DEFAULT_MIN_MS`/`DEFAULT_PAD_MS`); `ui/src/lib/appinfo.ts`'s
`OLD_PAIRING` wording is the row note in Your Devices (`CopyToMacScreen.oldPairing`).

release/0.2 (desktop 0.2.0 on v0.1.1, iOS ADR-088): `video_import.rs`, `crates/av-apple/src/import.rs`,
the Blur tab helpers in `ui/src/lib/editor.ts` and `sizeOptions` in `ui/src/lib/exporting.ts` came
from the phone (desktop ADR-092), and the Local Network texts are the Mac's; nothing ported.
`LocalDevice.prepare` (desktop ADR-094) is the Mac companion's and is not used here.

b5a7604 (desktop ADR-096 update): `landing::land_back` takes `alone`, and `landing::separate_ids` runs when
the Library is listed; the phone calls both from `rust/sc-mobile/src/engine.rs`. `app/src/editor.rs`'s and
`core.rs`'s `opening` lock is not ported: the engine actor does one thing at a time.

82de386 (desktop ADR-097 to ADR-100; iOS ADR-094 to ADR-097): `app/src/editor.rs`'s `zoom_to_clicks`,
`has_clicks` and the autosave fix (`Session.unsaved`) are in `rust/sc-mobile/src/editor.rs`; the steps of
`app/src/captions/auto.rs` are `new_captions_audio` and `new_captions_apply` in
`rust/sc-mobile/src/captions.rs`, its queue is `app/Sources/Captions/AutoCaptions.swift`. The zoom and
drawing helpers of `ui/src/lib/editor.ts` (`newZoom`, `zoomView`, `panZoom`, `drawnShape`, `reshape`,
`frameWith`) are `ZoomEdits.swift`, `DrawEdits.swift` and `FrameEdits.setFrame`.

cefbfb0 (desktop ADR-101; iOS ADR-098): `sc_core::cloud` and `sc_av_apple::icloud` are used as they are.
`app/src/icloud.rs` is `rust/sc-mobile/src/cloud.rs`; `CloudSheet.svelte` and the iCloud words of
`ui/src/lib/appinfo.ts` are `app/Sources/Cloud/`.

d6b3a32 (desktop ADR-103, ADR-104; iOS ADR-099, ADR-100): `newer` in `editor_state` and `export_options`, and the
vertical destination at 60 fps. The caption placement is `sc_core::captions`, used as it is.

23be14f: `LinkClient.close` gives its goodbye one second. SCLink is used as it is; nothing to port.

6c404af (desktop ADR-110 to ADR-117; iOS ADR-104 to ADR-107): `sc_core::{markers,edited,versions}` and the text
search are used as they are. `app/src/editor.rs`'s `versions`, `restore_version`, `export_frame` and the part of
an export are in `rust/sc-mobile/src/{editor,export_run,exports}.rs`, `app/src/sensitive.rs` is
`rust/sc-mobile/src/sensitive.rs`, `library_duplicate` and the comparing of copies are in `engine.rs`.
`SensitivePanel.svelte`, `MarkersPanel` and `VersionsPanel` are in `app/Sources/Editor/Panels/`; `find_local`, `Offer`
and the `edited_at` and `edited_base` keys of `app/src/handoff.rs` are `app/Sources/Link/Handoff.swift`. The
pointer (ADR-116) is drawn by the engine from `cursor.jsonl`. Not ported: switching the microphone and camera while
recording (ADR-117) and recorded shortcuts, which belong to the Mac's recorder.

4b2627d (desktop ADR-118; iOS ADR-108): `editor_state` reads the pointer's files outside the session's lock, as
`app/src/editor.rs` does; the `WANTED` counter of `app/src/sensitive.rs` and the order of `find_local` are ported.
Playback, the text search and SCLink are used as they are.

d25cc84 (desktop ADR-119; iOS ADR-110): `editor_add_take` and `editor_add_voice` join through
`sc_core::takes::{join_take, join_voice}` as the Mac's `take_join`; `move_file` is `sc_core::fsio`'s.
The order of `find_local` is `sc_core::edited::Copies::nearest`, asked through `library_nearest`. The phone's
`LinkHashCache`, file scan and free-space check are gone: SCLink's `LinkHashCache` (same file), `ProjectFiles` and
`DiskSpace` do it. The desktop's `LinkServer` changes (which key a connection used, hashing beside requests) come
with SCLink.

634d668 (desktop ADR-120 to ADR-125; iOS ADR-111): `app/src/editor_add.rs` is ported as `rust/sc-mobile/src/editor_add.rs`
(`add_picture`, `add_music`, `add_recording`; one at a time, ended when the session closes). `export_separate.rs` runs
`sc_export::separate`'s plan with the phone's writer for the videos and the engine's WAVs. Everything else,
the mixing of transitions included, is `sc_core`, `sc_player`, `sc_render` and `sc_export`. The panels follow
`ui/src/components/editor/{PictureInspector,TransitionRows,JoinSheet}.svelte` and `ui/src/lib/additions.ts`.

8dd8091 (desktop ADR-120 and ADR-126 to ADR-134; iOS ADR-114): `app/src/protocol.rs`'s pictures and sounds for the controls
are `rust/sc-mobile/src/editor_effects.rs`, `app/src/editor_add.rs`'s videos, stickers and sound effects are in
`rust/sc-mobile/src/editor_add.rs`, and the cover of an export, with the size limit it has to fit in, is in `export_run.rs`.
The rows follow
`ui/src/components/editor/{CropRows,LookRows,RampRows,CutoutRows,MotionRows,StickerSheet,EffectSheet}.svelte`, their sums
`ui/src/lib/effects.ts` (`EffectMath.swift`). People are found by the engine's `sc-av-apple`, as on the Mac.
Recording in clips (iOS ADR-113) is the phone's own; `edl_of_clips` in `rust/sc-mobile/src/assemble.rs` makes the timeline.

f8f0be1 (desktop ADR-135; iOS ADR-116): `app/src/editor_speech.rs` is ported as `rust/sc-mobile/src/editor_speech.rs`; a
sentence to listen to is a file in the temporary folder instead of an `sc:` address. `SpeechSheet.svelte`,
`SpeechRows.svelte` and `ui/src/lib/speech.ts` are `app/Sources/Editor/Speech/{SpeechSheet,SpeechRows,SpeechText,SpeechModel}.swift`.
The voice (`sc_voice`), speech in a project (`sc_core::speech`) and the captions from its text are used as they are;
`scripts/voice.sh` calls the engine's `third_party/voice/build.sh`.
