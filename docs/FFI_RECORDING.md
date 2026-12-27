# Recording JSON contract (Swift ⇄ Rust)

The JSON that crosses `Engine.recording_begin`, `recording_finish`, `recording_discard` and
`add_tracks` (docs/PLAN.md G.1, G.2, G.3). Swift builds the specs; Rust (`assemble.rs`) owns the
project files. All times are integer nanoseconds (`Int64` in Swift, `i64` in Rust). Every example
below is parsed by `rust/sc-mobile/tests/assemble_contract.rs`, which also writes one fixture per
shape into `rust/sc-mobile/tests/fixtures/`: `recording_begin_spec.json` (a camera take),
`recording_begin_import_spec.json` (an import), `recording_begin_reply.json`,
`recording_finish_result.json`, `recording_summary.json`, `add_tracks_spec.json`. The Rust types
are `sc_mobile::assemble::{BeginSpec, BeginReply, FinishResult, Summary, AddTracksSpec}`.

Fixtures are for the G.4 round trip (Swift decodes, re-encodes, compares the trees): each one
holds every key of its shape at least once and never `null`. An absent optional is left out,
which is what Swift's synthesized `Codable` writes for `nil`; Rust reads a missing key and an
explicit `null` the same way. Both begin fixtures are specs `begin` accepts (the test calls it).

## Writing the track files (G.3, the part Rust relies on)

- One `RecordingClock` per take; `t0` is the host time of the first accepted main-video frame.
- Every writer calls `startSession(atSourceTime: .zero)` and stamps each sample with its
  recording time (`rec = h − t0 − paused_before(h)`). File time is recording time. A track whose
  first sample comes later (the front camera 40 ms in, the microphone 5 ms in) simply starts
  later in its file.
- `first_sample_rec_ns` below is the recording time of the first sample Swift appended.

Rust turns that into `first_sample_offset_ns` per track (ADR draft
`docs/adr-drafts/assemble-offsets.md`): video tracks get `0`, because the video reader reports
file time; audio tracks get the audio reader's first output time
(`AudioReader::first_sample_file_ns`), which is `0` for AVFoundation files (its reader starts at
the session start) and the first sample's time for `.sctrk` files.

## `recording_begin(spec_json)`

```json
{
  "title": null,
  "case": "two_cameras",
  "tracks": [
    {"id": "screen-000", "kind": "screen", "video": {"width": 1920, "height": 1080, "fps": 30}},
    {"id": "camera", "kind": "camera", "video": {"width": 1280, "height": 720, "fps": 30},
     "device": {"id": "<uniqueID of the front camera>", "name": "Front Camera"}},
    {"id": "mic", "kind": "mic", "audio": {"sample_rate": 48000, "channels": 1}}
  ],
  "device": {"id": "<AVCaptureDevice.uniqueID of the main camera>", "name": "Back Camera"}
}
```

A screen take (ADR-058) names the screen instead of a camera:

```json
{
  "title": "Screen",
  "case": "screen",
  "tracks": [
    {"id": "screen-000", "kind": "screen", "video": {"width": 1200, "height": 1600, "fps": 60}},
    {"id": "mic", "kind": "mic", "audio": {"sample_rate": 48000, "channels": 1}},
    {"id": "device_audio", "kind": "device_audio", "audio": {"sample_rate": 48000, "channels": 2}}
  ],
  "screen": {"display_name": "iPad screen", "scale": 2.0,
             "frame_pt": {"x": 0, "y": 0, "w": 834, "h": 1194},
             "region_pt": {"x": 100, "y": 200, "w": 600, "h": 800}}
}
```

- `title`: optional; when null or blank the take is called "Recording", as on the desktop. The
  folder is `<YYYY-MM-DD HH.MM.SS> <title>.sc` in the projects folder.
- `case`: `two_cameras`, `one_camera`, `import_screen_recording`, `import_video` (the rows of
  the G.1 table) or `screen` (the device's own screen from the broadcast extension, ADR-058). It picks the segment source (`Camera { device_id, device_name }` with
  `own_chooser` for the camera cases; `Display { "ios:screen-recording", "iPhone screen
  recording" }` or `Camera { "ios:import", "Imported video" }` with `system_picker` for imports),
  the overlay (`cam0` on `camera`, the default placement, mirrored) and the mix entries (0 dB
  for every audio track), and `recording.extra["ios"] = {"origin":"import","kind":
  "screen_recording"|"video"}` for imports.
- `tracks[].kind`: `screen` (the main video: back camera, or the imported clip), `camera` (the
  front camera bubble), `mic`, `device_audio` (an imported clip's sound). Ids are fixed:
  `screen-000`, `camera`, `mic`, `device_audio`; each at most once.
- `tracks[].video` (`width`, `height`, `fps`, all > 0) is required for `screen` and `camera`;
  `tracks[].audio` (`sample_rate`, `channels`) for `mic` and `device_audio`. A track carries only
  its own medium: `audio` on `screen` or `camera`, or `video` on `mic` or `device_audio`, is
  refused (the phone's camera files have no sound; the microphone is its own track).
- `tracks[].mirror`: camera track only, optional (default `true`): whether the bubble is
  mirrored. The front camera is; the back camera, chosen for a screen take, is not.
- `tracks[].device`: optional; stored as that track's `device`. The main track takes the
  top-level `device` when it has none.
- Allowed tracks per case: `two_cameras` needs `camera`; `one_camera` has none; imports have
  only `screen-000` and optionally `device_audio`; `screen` has `screen-000` and optionally
  `camera` (the live camera bubble, where iOS lets the camera run during a screen recording),
  `mic` and `device_audio` (the sound of the apps on screen). `device_audio` belongs to imports
  and `screen`. `mic` is optional in the camera cases (the microphone toggle).
- `device`: required for the camera cases, ignored for imports and `screen`.
- `screen`: required for `screen`, refused otherwise. `display_name` ("iPhone screen", "iPad
  screen"), `scale` (`UIScreen.scale`), `frame_pt` (the whole screen, upright, in points) and,
  for a selection, `region_pt` (inside `frame_pt`, top-left origin). The segment source is
  `Display { "ios:screen", display_name, scale, frame_pt }`, or `Region { "ios:screen", scale,
  region_pt, method: "crop" }` for a selection (the picture is already cropped, as on the
  desktop), with `system_picker`; `recording.extra["ios"] = {"origin":"broadcast"}`.
  Optional `screen.capture` (iOS ADR-076), for diagnosis only: `{"orientation": <first frame's
  RPVideoSampleOrientationKey>, "natural_px": {"w","h"} (ReplayKit's buffer before turning),
  "orientation_changes": [{"rec_ns","orientation"}]}`; its fields are copied into
  `recording.extra["ios"]` (the list only when not empty). Without it the extra is as before.
- Any spec outside these rules is an error and leaves no folder behind.

Reply:

```json
{"id": "6f1c2b9a-4c1e-4d7b-9a51-2f0f6d8e7c10",
 "dir": "/var/mobile/Containers/Data/Application/X/Documents/2026-12-01 09.30.00 Recording.sc",
 "files": {"camera": "/var/mobile/Containers/Data/Application/X/Documents/2026-12-01 09.30.00 Recording.sc/tracks/camera.mov",
           "mic": "/var/mobile/Containers/Data/Application/X/Documents/2026-12-01 09.30.00 Recording.sc/tracks/mic.mov",
           "screen-000": "/var/mobile/Containers/Data/Application/X/Documents/2026-12-01 09.30.00 Recording.sc/tracks/screen-000.mov"}}
```

Swift writes each track to exactly the path in `files` (always `tracks/<id>.mov`). The project
is on disk in state `recording`, with every track declared and segment `s0` open, before the
first frame: a crash is recovered by `sc_record::recovery::scan` at the next launch, with no
journal needed. Rust holds the project's `.lock` from `begin` until `finish` or `discard`; after
a crash the lock names a dead process and the scan takes it over.

## `recording_finish(dir, result_json)`

`dir` (here and in `recording_discard`) is the reply's `dir`. Pass it back as returned; another
spelling of the same folder (`/var/mobile/…` against `/private/var/mobile/…` after
`resolvingSymlinksInPath`) also finds the lock `begin` holds, because Rust keys it by the
canonical path.

```json
{"t0_host_ns": 123456789000,
 "tracks": {"screen-000": {"first_sample_rec_ns": 0, "frames": 900, "dropped": 0},
            "camera": {"first_sample_rec_ns": 4000000, "frames": 899, "dropped": 1},
            "mic": {"first_sample_rec_ns": 1000000, "frames": 1440000, "dropped": 0}},
 "clips": [{"start_rec_ns": 0, "end_rec_ns": 12000000000, "speed": {"num": 1, "den": 1}},
           {"start_rec_ns": 18000000000, "end_rec_ns": 30000000000,
            "speed": {"num": 1, "den": 2}}]}
```

`clips` (optional, iOS ADR-113) are the parts of a take that was recorded in several goes, in
order: each becomes one clip of the timeline at its `speed`, and the recording between them (a
clip the user deleted while recording) stays in the files but not on the timeline. Without it,
or when none is at least 10 ms long, the timeline is the whole take as one clip.

`frames` counts video frames or audio sample frames (0 means "use the file's count");
`dropped` is stored in the track's health. A track that is missing from `tracks` or whose file
is missing, empty, unreadable or without samples is dropped with its overlay and mix entry, and
a warning, unless it is the main track. The take's length is the main track's probed length;
segment `s0` ends there, `stop_host_ns = t0 + length`, `pauses = []`, the EDL is `clips`, and
the state becomes `finalized`. Reply:

```json
{"id": "6f1c2b9a-4c1e-4d7b-9a51-2f0f6d8e7c10",
 "dir": "/var/mobile/Containers/Data/Application/X/Documents/2026-12-01 09.30.00 Recording.sc",
 "duration_ns": 30000000000,
 "warnings": ["camera track unreadable: the file is empty"]}
```

On an error (an unreadable main track, a project not in state `recording`) the project stays as
it was, so the recovery scan handles it at the next launch. Either way the lock is released.

## `recording_discard(dir)`

Deletes the take's folder. A folder that is already gone is fine; a folder that is not a `.sc`
project with a `project.json` is refused. No reply body.

## `add_tracks(dir, spec_json)` ("add yourself afterward")

Swift records the front camera and microphone into temporary files first (one
`RecordingClock`, `t0` = the clip's start host time `T` from
`AVPlayer.setRate(1, time: .zero, atHostTime: T)`, so file time is the clip's recording time),
then calls:

```json
{"t0_host_ns": 123456789000,
 "device": {"id": "<uniqueID of the front camera>", "name": "Front Camera"},
 "tracks": [
   {"kind": "camera", "file": "/var/mobile/Containers/Data/Application/X/tmp/add/camera.mov",
    "first_sample_rec_ns": 0, "frames": 300, "dropped": 0},
   {"kind": "mic", "file": "/var/mobile/Containers/Data/Application/X/tmp/add/mic.mov",
    "first_sample_rec_ns": 0, "frames": 480000, "dropped": 0,
    "audio": {"sample_rate": 48000, "channels": 1}}
 ]}
```

- `mirror`: optional (default `true`): whether the new bubble is mirrored (`false` for the back
  camera).
- `placement`: optional (iOS ADR-084): `{"center_norm": {"x": 0.2, "y": 0.3}, "size_norm": 0.2}`,
  where the user placed the bubble before recording. It becomes the `cam0` overlay's first
  keyframe, the size kept within the camera size limits and the centre inside the canvas (the
  editor's bubble rules); a value that is not a number is ignored. Absent (older apps): the
  default placement.
- `tracks[].kind`: `camera` or `mic`, each at most once. Optional `video` (camera only) /
  `audio` (mic only), same shapes as in `recording_begin`; the other medium is refused. When
  absent the size and frame rate are read from the file and audio is recorded as 48 kHz mono.
- Rust moves the files into `tracks/` under the right ids (`camera`; `mic`, or `mic-2` when the
  project already has a `mic` track, then `mic-3` …), appends the tracks (with
  `extra["ios"] = {"origin":"add_tracks","t0_host_ns":…}`), the `cam0` overlay (mirrored) and the
  mix entries, and saves atomically. The timeline plays every microphone track, each at its own
  gain (proved by `tests/assemble_add_tracks.rs`).
- An unreadable file is skipped with a warning; if none is readable nothing changes.
- Preconditions (G.1): state `finalized` or `recovered`, exactly one segment, no `camera` track
  yet, the project not locked. **The engine** checks that no editor session is open on `dir`
  before calling.

Reply: the same summary as `recording_finish`:

```json
{"id": "6f1c2b9a-4c1e-4d7b-9a51-2f0f6d8e7c10",
 "dir": "/var/mobile/Containers/Data/Application/X/Documents/2026-12-01 09.30.00 Recording.sc",
 "duration_ns": 30000000000, "warnings": []}
```
