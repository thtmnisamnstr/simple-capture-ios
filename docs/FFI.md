# The Rust/Swift boundary (`sc_mobile`)

What the Swift side codes against (docs/PLAN.md G.2). Every JSON shape is the desktop's: the
action names and replies of the Tauri `editor` and `app` commands and the payloads of the Tauri
events, so Swift mirrors port one-to-one from `engine/ui/src/lib/{editor,text,types,exporting,
appinfo}.ts`. Every fixture named below is a real example written by a host test
(`rust/sc-mobile/tests/json_fixtures.rs`) into `rust/sc-mobile/tests/fixtures/`; the Swift decode
test must decode each one. The recording calls (`recording_begin`, `recording_finish`,
`recording_discard`, `add_tracks`) and `ExportRun` are specified in docs/FFI_RECORDING.md and by
the export port.

Conventions:

- Times are integer nanoseconds (`*_ns`, `Int64` in Swift). Never `Double`.
- Every `args_json` is a JSON object; `""` means `{}`. Every reply is JSON text (`null` for
  actions that return nothing: decode it as an optional or ignore it).
- Errors cross as `ScError.Message { text }`; the text is user-facing English from the desktop.
- Paths in replies are absolute. Fixtures show them under
  `/var/mobile/Containers/Data/Application/APP/Documents` (the projects folder).
- Random ids in fixtures are replaced by `00000000-0000-4000-8000-00000000000N`; real ids are
  UUID v4 strings. Clock readings (`modified_s`, `bytes`, `created_at`, `first_frame_ms`,
  `frames_presented`) are fixed values in fixtures.
- Library actions name a project by its **folder name** (`args.name`, for example
  `"2026-12-01 10.00.00 Synthetic.sc"`), not by path, exactly like the desktop.

## Records and callbacks

```text
record EngineConfig { projects_dir, data_dir, fonts_dir, tmp_dir, app_version: String }
trait  EngineEvents { fn on_event(name: String, json: String) }   // called on Rust threads
enum   ScError { Message { text } }
```

- `projects_dir`: where `.sc` folders live (the app's `Documents/`).
- `data_dir`: app-private settings; the engine keeps `export.json` (export store) there.
- `fonts_dir`: the bundled fonts copied from `engine/assets/fonts` (the text renderer reads
  them from here).
- `tmp_dir`: scratch space.
- `on_event` is called from Rust threads (render, media, playback, export, the caller's).
  Decode the JSON and hop to the main actor; never call back into the engine from it.

## `Engine`

| Method | Notes |
|---|---|
| `Engine(cfg, events) throws` | Creates the folders, sets the fonts folder, removes every `.lock` inside `<projects>/*.sc` (none can be live at launch), runs the crash-recovery scan (`app("recovery_report")` returns its result), starts the render thread. |
| `app(action, args_json) throws -> String` | Actions below. |
| `recording_begin`, `recording_finish`, `recording_discard`, `add_tracks` | docs/FFI_RECORDING.md. `finish`, `discard` and `add_tracks` emit `library-changed` on success. `add_tracks` fails while the editor has that project open. |
| `open_editor(dir) throws -> EditorSession` | `dir` is the absolute project folder. Opening a project closes the one that was open (its `EditorSession` then fails every call with "this editor was closed"). Emits `editor-open`; starts the waveform and thumbnail thread (`editor-media`). Fails for a project in state `recording`, and for one whose track files are not all there ("This recording is missing files: tracks/mic.mov, …"). |
| `set_active(active)` | Synchronous. `false` returns only after: playback is paused (an `editor-playhead` with `playing:false` is emitted), unsaved edits are written to `project.json`, the render thread has parked after this call (an earlier park does not count), and no thumbnail or poster render is running. Call it from `sceneWillResignActive`. `true` resumes; follow it with `audio_reset()` and a `resize`. No GPU work starts while inactive: `poster` fails, thumbnails wait. |
| `memory_warning()` | Drops the silence-detection loudness cache and reopens the preview's decoders (freeing their caches); during playback the reopen waits until playback pauses. The session stays usable. |

### `app` actions

| Action | Args | Reply | Fixture |
|---|---|---|---|
| `library` | `{}` | `{root, free_bytes: null, items: [LibraryItem]}`, newest first. `free_bytes` is always `null` on the phone: Swift reads `volumeAvailableCapacityForImportantUsage` itself. A `.sc` folder whose `project.json` does not load is listed too, titled after its folder, `state: "damaged"`, with `unreadable` saying why ("This recording was made by a newer version of simple-capture.", "This recording has no project.json." or "This recording can't be read: …"); it can only be deleted. The `.sc-incoming` folder is never listed. | `app-library.json`, `app-library-unreadable.json` |
| `library_item` | `{name}` | `LibraryItem` or `null` when unreadable | `app-library-item.json`, `app-library-item-recovered.json` |
| `library_rename` | `{name, title}` | `{dir}`: the folder after the move (it follows the title, keeping its date). Emits `project-renamed` and `library-changed`. While the editor has the project open the folder moves when the editor closes. | `app-library-rename.json` |
| `library_land` | `{staged, device_id?, rev?}` | `{dir, name, already, fresh_id}`. Lands a project another device sent (staged under `.sc-incoming/`) with the Mac's rule, `sc_core::landing::land` (desktop ADR-084): refuses a project that doesn't load or lacks a file; `already` when this copy is here (same id or `imported_from.project_id` at the same `rev`, or identical files and project.json apart from `imported_from`), and the staging is then deleted; otherwise it lands named from its date and title (" 2" when taken), writes `imported_from{device_id, project_id, rev}`, and gets a fresh id when the Library has another project with its id. Without `rev` the staged files are hashed; the link passes the one it checked the files against. Emits `library-changed` unless `already`. | `app-library-land.json` |
| `library_land_back` | `{staged, device_id?, rev?, busy?}` | `{in_use: true}` with the staging untouched when the original is open, exporting, locked or one of the `busy` folders here; otherwise `{in_use: false, name, already, replaced, rev, kept}`. Lands a project another device sent back with `sc_core::landing::land_back` (desktop ADR-096, ADR-089): it replaces the Library project it was copied from while that one is unchanged, and the original goes to Recently Deleted; else it lands as a copy, `replaced: false`, and `kept` says why (`changed` or `gone`). `rev` is the replaced project's now. Emits `library-changed` unless `already`. | |
| `new_captions_audio` | `{project_id}` | `{path, track, sample_rate, duration_ns}` as `captions_audio`, for a project nobody needs to have open; null when it was deleted, has no sound or was captioned before (ADR-097). Changes no engine state, so Swift calls it beside the actor. | |
| `new_captions_apply` | `{project_id, track, transcript}` | `{waiting, count, dir}`. `waiting` when the project is exported or locked: ask again. Puts the captions in the open editor (one undo step, `editor-doc` event) or in `project.json` (`library-changed`); `count` 0 when it was captioned meanwhile or has no speech; `dir` is its folder now, null when deleted. | |
| `cloud_setup` | `{device_id, device_name, folder?}` | null. Where copies go: the app's iCloud container, or the plain `folder` in its place. Before it, every other `cloud_` action fails with "Turn on iCloud first." These actions may be called beside the actor (ADR-098). | |
| `cloud_status` | `{}` | `{ready, items: [{name, title, created_at?, duration_ns?, device_name, mine, copied_at, bytes, here_bytes, sent_bytes, in_library, problem?, usable}], running?: {op, title, done_bytes, total_bytes}, last?: {op, title, ok, cancelled?, already?, dir?, error?}}`, the types of `sc_core::cloud`. `ready` false: iCloud Drive is off. | |
| `cloud_put` / `cloud_take` | `{name}` (a project folder) / `{item}` | null at once; one copy runs at a time on its own thread. An open project is saved first. The end is a `cloud-changed` event with `last`; a taken copy also emits `library-changed`. | |
| `cloud_cancel` / `cloud_remove` / `cloud_expire` | `{}` / `{item}` / `{}` | null. `cloud_expire` deletes this device's copies older than 30 days. | |
| `library_based_on` | `{name, project_id, rev, edited_at?}` | `null`. The copy `name` replaced project `project_id` on another device, now at `rev`: writes that into its `imported_from.rev` (through the open editor when it is open there), so it can be sent back again. Nothing changes for a project not copied from `project_id`. | |
| `library_duplicate` | `{name}` | `{dir}`: a copy with a fresh id and " copy" after its title (desktop ADR-115). Saves the project first when it is open. Emits `library-changed`. | |
| `library_edits` / `library_edit` | `{}` / `{name}` | `{<folder name>: {at, base?}}` / `{at, base?}` or null: when the project was last changed, Unix milliseconds, and `at` of the copy it was made from (desktop ADR-114). A project last saved by a version that doesn't say is left out, or null | |
| `library_compare` | `{items: [{id, edited: {at, base?}, name?}]}` | one of `"same"`, `"newer"`, `"older"`, `"both"` or null for each: another device's copy next to the nearest one here, or next to the one in folder `name` | |
| `library_nearest` | `{project_id, edited?: {at, base?}, folder?}` | the folder of the copy here to open for a project another device has open (Handoff), or null: `sc_core::edited::Copies::nearest`. The one with the same last change, else one made from that version, else the project itself, else a copy of it; among equals the folder named `folder`, else the newest name | |
| `library_trash` | `{name}` | `null`. Moves the folder into `<projects>/.recently-deleted/` (ADR-067; the Mac moves it to the Trash), stamping `.deleted-at`: Swift asks the user first. Closes the editor first when it has the project open. Refused while a take is being written ("This recording is still in progress.") or exported. Works on an unreadable folder. Emits `library-changed`. | `app-library-trash.json` |
| `library_deleted` | `{}` | `{items: [LibraryItem + deleted_at_s]}`, most recently deleted first; also removes items deleted more than 30 days ago (as launch does). | (Swift `RecentlyDeletedTests`) |
| `library_restore` | `{name}` | `{dir}`: the folder moved back into the Library under a free name. Emits `library-changed`. | — |
| `library_purge` | `{name?}` | `{deleted: n}`: deletes one deleted project, or with no name all of them, for good. | — |
| `poster` | `{name}` | `{path}`: a 480 px wide PNG of the composed picture, cached as `<dir>/thumbs/poster-v1.png` (the desktop's file). Fails while inactive. | `app-poster.json` |
| `compose_still` | `{name, at_ns?: 0}` | `{path, canvas_px: {w,h}, screen: RectPx \| null}`: a PNG in the app's tmp folder of the composed picture at timeline time `at_ns` (screen and background as the editor and exports frame them), long side 1280 px, and where the screen landed on it. Add Yourself places the camera bubble on it (iOS ADR-084); the caller deletes the file. Fails while inactive. | `app-compose-still.json` |
| `fonts` | `{}` | `{bundled: [FontInfo], system: []}`. The phone offers bundled families only (D.5). | `app-fonts.json` |
| `recovery_report` | `{}` | `[RecoveryReportDto]` from the launch scan | `app-recovery-report.json` |
| `default_camera_key` | `{}` | `CameraKey` (the desktop's default bubble) | `app-default-camera-key.json` |
| `export_options` | `{name?}` | `ExportOptions` for the library project `name`, or the open editor's project when `name` is absent. Extra key `formats: ["mp4","mov","gif"]` lists what the phone writes. `available.video.<codec>.{best,fast}` is true for `h264` and `hevc` only; `gifski` is false. `newer` as in `state`. | `app-export-options.json` |
| `export_preset_save` | `{name, settings: ExportSettings}` | the export store `{last_format, per_format, presets}` | `app-export-preset-save.json` |
| `export_preset_delete` | `{name}` | the export store | `app-export-preset-delete.json` |
| `debug_make_demo` | `{seconds?: 2..600 = 6, camera?: false, title?: "Demo", sctrk?: false, newer?: false}` | `LibraryItem` of the new project. Debug builds only. Emits `library-changed`. | `app-debug-make-demo.json` |
| `debug_make_store_demo` | `{portrait?: false, library?: true, fps?: 1..30 = 30, sctrk?: false}` | `LibraryItem` of "Quarterly plan", the edited project of the App Store screenshots' synthetic Library (ADR-086). Debug builds only. Emits `library-changed`. | none |

`LibraryItem` is `{dir, title, created_at, state, duration_ns, edited_ns, bytes, has_camera,
modified_s, recovery?}` (`state`: `recording`, `finalized`, `recovered`, `damaged`; `recovery`
only for recovered and damaged projects). Badge "Recovered" when `state == "recovered"`.

The demo project (M1.2) is 1280×720 at 30 fps with a mono 48 kHz `mic` track carrying a 30 ms
1 kHz click at the start of every second; the top eighth of the picture flashes white on the
frame of each click, so sync is visible. With `camera: true` it adds a 480×480 `camera` track
and the default bubble. Tracks are `.mov` written through AVFoundation (HEVC, falling back to
H.264 when the device cannot encode HEVC, then to the synthetic `.sctrk` format; the simulator
tries H.264 first because its HEVC encoder is software and about six times slower than real
time); `sctrk: true` forces `.sctrk`, which the engine reads on every platform. Writing takes
about real time (6 s by default), so call it from the `EngineClient` actor, never the main actor.

## `EditorSession`

| Method | Notes |
|---|---|
| `call(action, args_json) throws -> String` | The desktop editor dispatcher, actions below. |
| `seek(tl_ns)` | Moves the playhead; safe from the main thread. Ignored on a closed session. |
| `attach_layer(layer, width_px, height_px) throws` | `layer` is `UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))`. Set `contentsScale` and `drawableSize` first; the size is in drawable pixels. Returns once the render thread has made the surface (or failed). A second attach replaces the first. **If it throws, the engine holds no reference to the layer** (a request the render thread did not pick up within 5 s is withdrawn, and any earlier attached layer is dropped too), so Swift may treat the view as not attached; calling `detach_layer()` afterwards is still safe and cheap. Keep the layer alive until attach returns either way. |
| `resize(width_px, height_px)` | New drawable size; safe from the main thread. |
| `detach_layer()` | Synchronous: the surface is dropped before it returns. Keep the layer alive until then. |
| `audio_reset()` | Rebuilds the audio output (interruption ended, route change, foreground). Keeps playing if it was. |
| `start_export(settings_json, range_json, out_path) throws -> ExportRun` | `settings_json` is an `ExportSettings` object; `range_json` is `[a_tl_ns, b_tl_ns]` to export only that part, or `null` (desktop ADR-112). Pauses, saves the project, refuses anything but MP4/MOV with H.264 or HEVC and AAC or no sound, and GIF (the desktop's MOV default is ProRes + PCM, so set `video` and `audio` before exporting MOV), remembers the settings per format in the export store, then hands over to `ExportRun`. Export events carry `id` = the project folder path. |
| `close() throws` | Pauses, saves, moves the folder to a changed title, releases the project. Closing twice is fine. Dropping the last reference to the current session closes it too. Both act only on this handle's own session: closing or dropping a stale handle (one whose project was replaced by a later `open_editor`) never touches the project that is open now, even when it races that `open_editor` on another thread. |

### `call` actions

| Action | Args | Reply | Fixture |
|---|---|---|---|
| `state` | `{}` | `EditorState`: `{project_dir, title, rec_len_ns, fps, tracks:[{id,kind}], segments:[{id,start_rec_ns,end_rec_ns}], doc, newer, revision, can_undo, can_redo, playhead_tl_ns, playing, clipboard_ns, frames_presented, first_frame_ms}`. `newer` is the sentence to show when the project has something this version leaves out, or null (desktop ADR-103) | `editor-state.json` |
| `edit` | `{op: EditOp, coalesce?: String}` | `DocUpdate` `{doc, revision, can_undo, can_redo, playhead_tl_ns}` when the document changed (and an `editor-doc` event), else `{revision}` | `editor-edit.json`, `editor-edit-unchanged.json`; one example per op in `roundtrip-editop-*.json` |
| `undo`, `redo` | `{}` | `DocUpdate` or `{revision}` | `editor-undo.json`, `editor-redo.json` |
| `seal` | `{}` | `{revision}`: ends the current coalescing run | `editor-seal.json` |
| `copy` | `{range: {ids?: [String]} or {a_tl_ns, b_tl_ns}}` | `{clipboard_ns}` | `editor-copy.json` |
| `cut` | same as `copy` | `DocUpdate` plus `clipboard_ns` | `editor-cut.json` |
| `paste` | `{at_tl_ns}` | `DocUpdate` | `editor-paste.json` |
| `play` | `{from_tl_ns?}` | `{playhead_tl_ns, playing: true}` (from the start when at the end) | `editor-play.json` |
| `pause` | `{}` | `{playhead_tl_ns, playing: false}` | `editor-pause.json` |
| `add_take` | `{take: {camera: AddTrack, mic?: AddTrack, device?, t0_rec_ns, end_rec_ns, at_tl_ns}}` (`assemble::TakeSpec`; files in the take's own time) | The editor state, plus `warnings`. Desktop ADR-080 / iOS ADR-065: the files move into `tracks/` as `camera-N` / `mic-N` (marked `take`), the take's clip goes on the camera lane at `at_tl_ns` (overwriting) as one undo step, playback restarts with the new tracks. The project is saved with the files (`sc_core::takes::join_take`, desktop ADR-119): when that fails, or the take doesn't fit, the error comes back, the files stay where they were recorded and the project is as before. | — |
| `add_voice` | `{voice: {mic: AddTrack, device?, at_tl_ns}}` (`assemble::VoiceSpec`; file time 0 is when the timeline started playing at `at_tl_ns`) | The editor state. Desktop ADR-106 / iOS ADR-101: one undo step, all or nothing as `add_take` (`join_voice`) |
| `sound_fix` | `{even_loudness, less_noise}` | As `edit`. Desktop ADR-107: listens to each voice that was not measured before, so it can take a few seconds |
| `add_picture` | `{path}` | The editor state plus `added: {picture: id}`. Copies the picture into `<dir>/assets/` and shows it at the playhead, as one undo step (desktop ADR-121). `add_picture` to `add_effect` are called beside the actor, run one at a time and end when the project closes; `added` names what is new, so Swift can select it | |
| `add_asset` | `{path}` | `{file}`: the picture copied into `<dir>/assets/` for an edit that is about to name it (a cover, or what is behind a person). Changes no edit | |
| `add_music`, `add_video` | `{path, name?}` / `{path, video, name?, at_tl_ns}` | The editor state. Music is decoded by AVFoundation into a track of its own (desktop ADR-122). `video` is the `path` converted as an import is; its sound becomes a track beside it (desktop ADR-129) | |
| `add_recording` | `{name, part?: "all"/"screen"/"camera"/"sound", at_tl_ns}` | The editor state. Joins the Library project in folder `name` (desktop ADR-124) | |
| `add_sticker`, `add_effect` | `{id}` | The editor state: the sticker (desktop ADR-134) or sound effect (ADR-131) at the playhead | |
| `speech_voices` | `{}` | `{ready, voices: [{id, name, accent, woman}]}`; `ready` is false when the app was built without the voice. Desktop ADR-135 / iOS ADR-116 | `editor-speech-voices.json` |
| `speech_look` | `{asked: {text, voice, speed, say_as: [{word, say}]}}` | `{lines: [{text, ends_paragraph}], guessed, left_out, seconds}`: the sentences, the words it had to guess and those it can't say. Opens no voice | `editor-speech-look.json` |
| `speech_listen` | `{asked, line}` | `{path}`: that sentence as a WAV in the app's `tmp/speech`, or null when stopped. Beside the actor, as `speech_add` | |
| `speech_stop`, `speech_close` | `{}` | null. Stops what is being made; `speech_close` lets go of the voice too, about 0.4 GB | |
| `speech_add` | `{asked, instead?, at_markers, captions}` | The editor state, or null when stopped. A sound for each sentence, from the playhead, as one undo step; `instead` names the track whose text changes. Emits `speech-progress` | |
| `speech_status` | `{}` | `{words, count, stale}`: the words of the speech that is heard, and the captions made of it | `editor-speech-status.json` |
| `speech_caption`, `speech_uncaption` | `{}` | `DocUpdate` plus `{count}`: captions from the text, in place of the ones made before; or without them | |
| `effects` | `{}` | `{filters, ramps, voices, sounds, caption_looks}`: what can be chosen, each with an id and a name | `editor-effects.json` |
| `stickers` | `{}` | `[{group, items: [{id, name, …}]}]` | `editor-stickers.json` |
| `sticker_picture`, `effect_sound` | `{id}` | `{path}`: a 160 px PNG or a WAV in the app's `tmp/effects`, made once | |
| `looks_strip` | `{lane, step_ms, index}` or `{asset}` | `{path}`: a thumbnail or a picture of the project as it is and with each filter, side by side in the order of `effects.filters` (desktop ADR-126). Fails while inactive | |
| `whole_screen` | `{rec_ns}` | `{path}`: the screen as it was recorded then, before any crop | |
| `cover` | `{}` | `{path}`: the project's cover or, without one, its poster. Saves first. Fails while inactive | |
| `set_muted` | `{muted}` | `{muted}`. Mutes playback while a camera take records (the microphone would hear it); set back to false after. | — |
| `silences` | `{threshold_db?, min_ms? = 1000, pad_ms? = 150}` | `{ranges: [[a_tl_ns, b_tl_ns]], removed_ns, duration_ns, threshold_db, suggested_db}`; apply with `edit` `delete_ranges` | `editor-silences.json` |
| `zoom_to_clicks` | `{}` | `DocUpdate`: zooms from the recording's clicks in place of the `auto` ones (desktop ADR-099); fails when it kept none (`state.has_clicks` false) | |
| `export_frame` | `{tl_ns}` | `{path}`: the composed picture at that time at the project's full size, a PNG in the app's `tmp/frames`, which the next one empties (desktop ADR-112) | |
| `sensitive_find` | `{}` | `[{kind, text, places: [{start_rec_ns, end_rec_ns, rect_norm}]}]`, or null when stopped (desktop ADR-113). Takes a while: call it beside the actor. Emits `sensitive-progress`. Hide them with `edit` `add_redactions` | |
| `sensitive_stop` | `{}` | null. Stops a running `sensitive_find` | |
| `versions` | `{}` | `[{name, at, duration_ns}]`, newest first: earlier saves of the edits (desktop ADR-115) | |
| `restore_version` | `{name}` | `DocUpdate`: that version's edits as one undo step | |
| `rename` | `{title}` | the project folder (string). Emits `project-renamed`, `library-changed`; the folder moves when the project closes | `editor-rename.json` |
| `background_image` | `{path}` (PNG or JPEG, at most 64 MB) | `Background` `{kind:"image", asset, sha256, fit, focus_norm}`; the file is copied into `<dir>/assets/`. Apply with `edit` `set_canvas`. | `editor-background-image.json` |
| `fonts` | `{}` | as `app("fonts")` | `editor-fonts.json` |
| `export_options` | `{}` | as `app("export_options")` for this project | `editor-export-options.json` |
| `export_estimate` | `{settings: ExportSettings, out_path?, range?: [a_tl_ns, b_tl_ns]}` | `ExportEstimate` `{canvas, fps, frames, duration_ns, file, bytes_low, bytes_high, seconds, audio, less_compatible, too_large_for_fast, size_preview, notes}`; `notes` says what the app it is made for won't take (desktop ADR-120); fails for a format the phone does not write | `editor-export-estimate.json` |
| `export_preset_save`, `export_preset_delete` | as `app` | the export store | (as `app`) |
| `captions_status` | `{}` | `CaptionsStatus` `{available: true, track: "mic"/"device_audio"/"system_audio"/null, cached: [locale], count, captions: {v, track, locale, fingerprint} or null, fingerprint, regenerate}`; see Captions below | `editor-captions-status.json` |
| `captions_audio` | `{track?}` | `{path, track, sample_rate: 16000, duration_ns}`: writes `<dir>/thumbs/speech-<track>.wav` | `editor-captions-audio.json` |
| `captions_apply` | `{transcript: {v: 1, locale, words: [{start_ns, end_ns, text}]}, track?}` or `{locale, track?}` | `DocUpdate` (or `{revision}` when nothing changed) plus `{count, locale, track}` | `editor-captions-apply.json` |
| `captions_remove` | `{}` | `DocUpdate` (or `{revision}`) plus `{removed}` | `editor-captions-remove.json` |

Not here, unlike the desktop: `open` (use `Engine.open_editor`), `seek`, `close` and `export_start`
(methods above), `rect` (the layer is the whole preview), `pick_color`, `choose_folder`, `copy_file`,
`open_file` and `export`. They fail with "unknown editor action".

Thumbnails and waveforms are files Swift reads directly (the desktop served them through its
`sc://` protocol), named exactly as on the Mac:

- Screen lane: `<dir>/thumbs/t<step_ms>-<index>.png`; camera lane: `<dir>/thumbs/c<step_ms>-<index>.png`.
  `step_ms`, `count`, the PNG size `w`×`h` (height 96) and the indexes that are `ready` come in
  `editor-media` events.
- Waveforms: `<dir>/thumbs/peaks-v1.bin` (all audio), `peaks-mic-v1.bin`, `peaks-system-v1.bin`
  (device and system audio): one byte per 10 ms of recording time, `sqrt(peak) × 255`.

## Captions

docs/PLAN.md G.7 and M10. A caption is an ordinary `TextItem` whose `extra` holds
`caption: {v: 1, track, locale, words: [[start_ns, end_ns, text]]}` (word times relative to the
item); the output's `extra` holds `captions: {v: 1, track, locale, fingerprint}`. Both are
written by `sc_core::captions`; Swift declares them as optional mirror fields and never builds
them.

- **Track.** `mic` if the recording has one, else `device_audio`, else `system_audio`
  (`captions_status.track`; null when there is no sound). `track` arguments override it with one
  of those three names. All of a kind's tracks are summed (they never overlap in time).
- **Generate.** `captions_audio` writes a 16 kHz mono 16-bit PCM WAV of the track in recording
  time from 0 to the recording's length (silence where the track has no samples), so the WAV's
  time is recording time. Swift runs `SCSpeech.Transcriber.transcribe(wav:locale:)` on it and
  passes the transcript to `captions_apply`, which writes it to
  `<dir>/thumbs/transcript-v1-<track>-<locale>.json`, deletes the WAV, places the words with
  `to_timeline` and `group`, deletes every item that has the `caption` key, adds the new ones
  (a bottom-centre preset revealing the words with the `words` in-animation) and stores
  `output.captions`. Everything is one `History` commit: one undo step.
- **Regenerate.** `captions_apply {locale}` uses the saved transcript (no recognizer). The
  status' `regenerate` is true when captions exist and `output.captions.fingerprint` differs
  from the current `fingerprint` (clips were cut, moved, sped up, muted or hidden).
- **Remove.** `captions_remove` deletes every item with the `caption` key (any version) and
  `output.captions`; one undo step.
- **Edits.** A caption is restyled, moved and retimed with `edit` `upsert_text` like any text;
  the `caption` key rides along in the mirror and is kept.
- **Locales** are BCP 47 (`en-US`); only letters, digits, `-` and `_` are accepted, since the
  locale names the cache file.
- **Tests** never use a microphone, a model or the network: Rust tests pass a transcript to
  `captions_apply`; the app's debug builds read `SC_CAPTIONS_FAKE` (a transcript file path, or
  the JSON itself) and use a fake recognizer; `SC_CAPTIONS_FAKE_MODEL=missing` makes its model
  need "Download from Apple" first.

## Events

| Name | Payload | Fixture |
|---|---|---|
| `editor-open` | `{project_dir}` | `event-editor-open.json` |
| `editor-doc` | `DocUpdate` | `event-editor-doc.json` |
| `editor-playhead` | `{tl_ns, playing}`; every 33 ms while playing, once on play, pause and at the end | `event-editor-playhead.json` |
| `editor-frame` | `{text: [{id, quad: [[x,y]×4], unresolved}], pictures: [{id, quad}], native: true, canvas_px: {w,h}, rect: {x,y,w,h}, camera: {x,y,w,h} or null, screen: {x,y,w,h} or null, rec_ns, camera_rec_ns, segment}`; sent when what the preview shows changes. **Coordinates are drawable pixels of the attached layer** (the desktop sends points): divide by the layer's `contentsScale`. `rect` is where the canvas sits in the layer; `camera`, `screen` and the quads of texts and pictures are relative to the canvas. | `event-editor-frame.json` |
| `editor-media` | `{session, peaks: true, peaks_per_s: 100}` or `{session, thumbs: {step_ms, count, w, h, ready: [Int]}}` or `{session, camera_thumbs: {…}}` | `event-editor-media-peaks.json`, `event-editor-media-thumbs.json`, `event-editor-media-camera-thumbs.json` |
| `speech-progress` | `{session, fraction}`: how much of a `speech_add` is made | |
| `export-state` | `{id, state: "preparing"/"rendering"/"finalizing"/"canceled"}`, `{id, state: "done", path}`, `{id, state: "failed", error}` | `event-export-state-*.json` |
| `export-progress` | `{id, frames_done, frames_total, fps, eta_s}` (`eta_s` may be null) | `event-export-progress.json`, `event-export-progress-no-eta.json` |
| `library-changed` | `{}` | `event-library-changed.json` |
| `project-renamed` | `{from, to, title}` | `event-project-renamed.json` |
| `engine-log` | `{level: "error"/"warn"/"info", target, message}`: every engine `tracing` event at info or above | `event-engine-log.json` |

## Round-trip fixtures

Types Swift sends back inside an op, each with every field set away from its default:

| Type | Fixture |
|---|---|
| `TextItem` (linear fill, with the `caption` key of G.7) | `roundtrip-text-item.json` |
| `TextItem` (solid fill) | `roundtrip-text-item-solid-fill.json` |
| `Redaction` | `roundtrip-redaction.json` |
| `Canvas` with each `Background` | `roundtrip-canvas-solid.json`, `-linear`, `-radial`, `-image` |
| `CameraKey` | `roundtrip-camera-key.json` |
| `SegmentFraming` | `roundtrip-segment-framing.json` |
| `Speed` | `roundtrip-speed.json` |
| `ExportSettings` (custom quality + `times` loop, target size + `once`, GIF + tier + `forever`) | `roundtrip-export-settings-custom.json`, `-target-size`, `-gif` |
| `EditOp`, one per op | `roundtrip-editop-*.json` |

`extra` maps are empty in these values except the plan-named `caption` key, which the Swift
mirror declares as an explicit optional field.

## Threads and lifecycle

- `call`, `app` and the recording calls may block (disk, decoding); make them from the
  `EngineClient` actor. `seek`, `resize` and `set_active` are cheap and main-thread safe.
- The render thread lives as long as the `Engine`. It draws only while a layer is attached, the
  app is active and something changed. It also runs the 400 ms autosave.
- Scene will resign active: `set_active(false)`. Became active: `set_active(true)`,
  `audio_reset()`, `resize(...)`. Memory warning: `memory_warning()`.
