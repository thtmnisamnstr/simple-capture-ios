## ADR-XXX: Timeline lanes on iPhone and iPad

- **Status:** Proposed (timeline stream, 2026-12-01)
- **Context:** The desktop timeline shows a screen lane with the system-audio (or main) waveform
  painted inside each clip, a camera lane with the microphone waveform inside it, a text lane and,
  when there are any, a blur lane. docs/PLAN.md D.8 asks for a compact iPhone timeline and, in
  regular width, "a taller timeline across the bottom showing every lane at once (text, blur,
  video, camera, audio waveforms)". The plan does not say which lanes the compact layout shows.
- **Evidence:** Timeline.svelte `paint()` draws peaks in the bottom 16 px of each 64 px clip;
  Editor.svelte passes `peaks={overlay ? systemPeaks : peaks}` and `cameraPeaks={micPeaks}`;
  docs/PLAN.md D.8 Editor row.
- **Decision:**
  - Sound gets its own lanes (`TimelineAudioLane`, one per track with peaks), drawn under the
    clips of the track it plays with (`follows: .main` or `.camera`), so a 56-point video lane
    shows thumbnails only and waveforms are tall enough to read. Tapping a waveform selects the
    clip it belongs to.
  - Compact (horizontal size class compact): the video lane and one sound lane (the first that
    follows the main track), plus the lane of `focusLane` (set by the open tool) or, when that is
    nil, the lane of the current selection (text, blur or camera).
  - Tall (regular width): a header column with lane names, then text, blur (only when there are
    blur boxes, as on the desktop), video, camera (when the project has one), then every sound lane.
  - Lane heights holding text (ruler, text and blur rows, header column) scale with Dynamic Type;
    video and sound lanes keep fixed heights. Ruler labels spread further apart at large sizes.
  - The view model (`TimelineModel`) is independent of the engine mirrors; the editor maps `Doc`,
    `editor-media` thumbnails and peaks onto it. Blur boxes become one item per appearance through
    `TimelineSpanItem.blurItems` (the desktop's `onTimeline`).
- **Alternatives:** Waveforms inside clips as on the desktop (too short on a phone at 56 points);
  every lane on the phone (too tall next to the preview); a lane picker control (one more control;
  the selection and the open tool already say which lane matters).
- **Consequences:** The integrator sets `focusLane` when a tool opens and supplies thumbnails
  through `TimelineView.thumbnail`. Layout switches on the size class, never on device type.
