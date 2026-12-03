# Changelog

## 0.1.0 (unreleased)

The first release of simple-capture for iPhone and iPad: a camera recorder and light video editor
that shares its project format with simple-capture for Mac. No account, and the app never
connects to the internet.

### Library
- Every project as a poster with its title, length and date, in a grid that gains columns on
  wider screens. Rename, delete (with a confirmation), export and Add Yourself from a project's
  menu; "Recovered" badges on takes saved after a crash.
- Projects live in the app's Documents folder, visible in the Files app, so a project can be
  copied to a Mac and opened in simple-capture for Mac.

### Record
- The back and front cameras at once on models that support it, or one camera, with the
  microphone and a level meter. Each camera and the microphone are written to their own
  crash-safe track; the next launch recovers a take that was cut short.
- Pause and resume; orientation locks while recording; recording stops cleanly on low storage,
  overheating or a phone call.

### Import and Add Yourself
- Import a screen recording made with the iPhone's or iPad's built-in screen recorder, or any
  video, through the system photo picker (no Photos permission). Clips are converted to upright,
  standard-range video, including HDR, rotated and 60 fps clips.
- Add Yourself: play a project while the front camera and microphone record you, and add the
  result as a camera bubble and a second microphone track, in sync. With headphones the clip
  plays aloud; without them it plays silently.

### Edit
- A timeline with thumbnails and waveforms: pinch to zoom, scrub, split, trim, delete a clip or
  a range, duplicate, reorder, copy, cut and paste, speed with pitch kept, mute, snapping, undo
  and redo, and autosave.
- Camera bubble: drag and pinch on the preview, shapes and sizes, keyframes, and camera and
  screen tracks that can be unlinked and slid apart.
- Frame: six output shapes from 16:9 to 9:16 with a solid, gradient or picture background, and
  Fit or Fill for the whole video or per section.
- Audio: on or off and volume per track.
- Text with the desktop's styles and presets: fonts, outlines, shadows, glow, boxes, gradients
  and in, out and loop animations, moved, resized and rotated on the preview.
- Blur and black boxes drawn on the preview with their own timing.
- Remove Silences: a suggested level, the list of quiet parts, and one-step removal.

### Export
- MP4 (H.264 or HEVC), MOV (H.264 or HEVC) and GIF, with quality, frame rate and size choices,
  Made-for settings (email, Slack and Teams, YouTube, GIF), named presets, the last settings per
  format, and a size and time estimate.
- Save to Photos (add-only permission) or Files. The screen stays awake during an export, and
  an export interrupted by leaving the app starts again from the beginning.

### Settings
- Recording defaults (cameras, microphone, frame rate), storage used per project and free
  space, the licenses of the bundled software, and the privacy policy.
