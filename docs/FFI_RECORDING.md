# Recording JSON contract (Swift ⇄ Rust)

The JSON that crosses `Engine.recording_begin`, `recording_finish`, `recording_discard` and
`add_tracks` (docs/PLAN.md G.1, G.2, G.3). Swift builds the specs; Rust (`assemble.rs`) owns the
project files. All times are integer nanoseconds (`Int64` in Swift, `i64` in Rust).

## `recording_begin(spec_json)`

```json
{
  "title": null,
  "case": "two_cameras",
  "tracks": [
    {"id": "screen-000", "kind": "screen", "video": {"width": 1920, "height": 1080, "fps": 30}},
    {"id": "camera", "kind": "camera", "video": {"width": 1280, "height": 720, "fps": 30}},
    {"id": "mic", "kind": "mic", "audio": {"sample_rate": 48000, "channels": 1}}
  ],
  "device": {"id": "<AVCaptureDevice.uniqueID of the main camera>", "name": "Back Camera"}
}
```

- `title`: optional; when null Rust names the take the way the desktop does.
- `case`: `two_cameras`, `one_camera`, `import_screen_recording` or `import_video` (the rows of
  the G.1 table). It picks the segment source (`Camera { device_id, device_name }` with
  `own_chooser` for the camera cases; `Display { "ios:screen-recording", "iPhone screen
  recording" }` or `Camera { "ios:import", "Imported video" }` with `system_picker` for imports),
  the overlay and the mix entries, and `recording.extra["ios"]` for imports.
- `tracks[].kind`: `screen` (the main video: back camera, or the imported clip), `camera` (the
  front camera bubble), `mic`, `device_audio` (an imported clip's sound). Ids are fixed:
  `screen-000`, `camera`, `mic`, `device_audio`.
- `device`: required for the camera cases, ignored for imports.

Reply:

```json
{"id": "<project id>", "dir": "/abs/…/<name>.sc",
 "files": {"screen-000": "/abs/…/tracks/screen-000.mov", "camera": "…", "mic": "…"}}
```

Swift writes each track to exactly the path in `files`.

## `recording_finish(dir, result_json)`

```json
{"t0_host_ns": 123456789000,
 "tracks": {"screen-000": {"first_sample_rec_ns": 0, "frames": 900, "dropped": 0},
            "camera": {"first_sample_rec_ns": 4000000, "frames": 899, "dropped": 1},
            "mic": {"first_sample_rec_ns": 1000000, "frames": 1440000, "dropped": 0}}}
```

`frames` counts video frames or audio sample frames. A track that is missing from `tracks` or
whose file is unreadable is dropped (with a warning) unless it is the main track. Reply:

```json
{"id": "…", "dir": "…", "duration_ns": 30000000000, "warnings": ["camera track unreadable: …"]}
```

On an error the project stays in state `recording` so the recovery scan handles it.

## `recording_discard(dir)`

Deletes the take. No reply body.

## `add_tracks(dir, spec_json)` ("add yourself afterward")

Swift records the front camera and microphone into temporary files first (one
`RecordingClock`, `t0` = the clip's start host time), then calls:

```json
{"t0_host_ns": 123456789000,
 "device": {"id": "…", "name": "Front Camera"},
 "tracks": [
   {"kind": "camera", "file": "/abs/tmp/camera.mov", "first_sample_rec_ns": 0, "frames": 300, "dropped": 0},
   {"kind": "mic", "file": "/abs/tmp/mic.mov", "first_sample_rec_ns": 0, "frames": 480000, "dropped": 0}
 ]}
```

Rust moves the files into `tracks/` under the right ids (`camera`; `mic`, or `mic-2` when the
project already has a `mic` track), appends the tracks, the `cam0` overlay and the mix entries,
and saves atomically. Preconditions (G.1): state `finalized` or `recovered`, exactly one segment,
no `camera` track yet, no editor session open. Reply: the same summary as `recording_finish`.
