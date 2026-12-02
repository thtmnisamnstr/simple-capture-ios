## ADR-XXX: Text, blur boxes and Remove Silences on the phone and iPad

- **Status:** Accepted (layer 3, stream m5; provisional until ★ Gate M5).
- **Context:** docs/PLAN.md M5.1–M5.3 asks for the desktop's text tool, blur and black boxes and
  Remove Silences, "ported from engine/ui/src/lib/text.ts and the desktop text panel", but is
  silent on how a touch screen replaces the desktop's mouse gestures (double-click to type,
  pointer-captured handle drags, the screen eyedropper, the floating Remove Silences popover,
  keyboard-only text copy/paste) and on how the separate tool panels and the preview overlay
  share state.
- **Evidence:** engine/ui/src/routes/Editor.svelte (`addText`, `onTextMove`, `addBlur`,
  `blurMove`, `textChange`, the inline `<textarea>`), engine/ui/src/components/editor/
  TextInspector.svelte, SilencePanel.svelte and engine/ui/src/lib/text.ts, editor.ts; docs/FFI.md
  (`pick_color` is not on the phone; `silences` defaults `min_ms` 750 and `pad_ms` 150; the
  `editor-frame` event is in drawable pixels and quads are relative to the canvas).
- **Decision:**
  - The text model is a line-for-line Swift port (`Editor/Text/TextStyling.swift`): defaults,
    the ten presets, animation, easing and weight lists, `setFamily`, gradient, effects, box,
    `animDurations`, `snapAngle`, `snapPos`. Every change is a whole-item `upsert_text`, as on
    the desktop; slider and gesture drags use the desktop's coalescing keys and end with
    `seal`, so a drag is exactly one undo step.
  - Edits go through one ordered queue per editor (`LiveEdit`) that keeps only the newest value
    of a drag while one is in flight (the desktop throttles to one per animation frame), and
    panel controls build each change on the item last sent, so a quick second change never
    reverts the first.
  - Gestures: tap selects; drag moves (snapping to centre, thirds and 5 % margins with pink
    guides); pinch or a corner handle scales (0.2–6); twist or the round handle rotates
    (snapping at 0°, ±15°, ±90°, 180°); double-tap types on the text in place with a clear-ink
    field whose caret sits over the engine-drawn text (the desktop's transparent textarea), with
    a Done button above it. Handles are drawn small but take 44-point touches. VoiceOver gets
    named actions (type, move, larger, smaller, rotate) on each preview item.
  - The eyedropper is the system colour picker's own (it can sample the screen); the desktop's
    `pick_color` does not exist on the phone. Only bundled font families are offered (D.5); the
    app registers the bundled font files for its own process so presets and the inline field
    show the real faces.
  - Blur boxes: Add puts the desktop's default box at the playhead (key B on the desktop); Draw
    arms a one-shot drag on the preview to draw the box where it is needed ("draw on the
    preview" in M5.2). Draw is explicit so the drawing surface never sits over the camera
    bubble's gestures otherwise. A selected box shows the desktop's Blur / Black / Delete bar.
  - Remove Silences is a tool panel (sheet or inspector) rather than a popover. It behaves as
    the desktop's: re-asks `silences` 120 ms after the level, the shortest length or the
    document changes, starts at the suggested level, offers "Use the Suggested Level", shades
    the found ranges on the timeline through `EditorModel.marks` while open, and removes them
    with one `delete_ranges`. It adds the list of found ranges the plan asks for (tap one to
    move the playhead there). It sends `threshold_db` and `min_ms` only, as the desktop does, so
    the padding is the engine's default.
  - New text moves the playhead to where its in animation ends. The desktop leaves the playhead
    at the text's start, where the default Pop has drawn nothing yet, so there is no text on the
    preview to touch; on a touch screen the new text must be visible to be dragged or typed on.
  - Recent text styles live in UserDefaults (`sc.text.recent`, six newest) instead of the
    desktop's localStorage. New text uses the style of the last text change in this editor.
  - Text copy/paste with ⌘C/⌘V belongs to the keyboard-shortcut work of M8; the panel has
    Duplicate, Bring to Front, Send to Back and Delete.
- **Alternatives:** A UIKit overlay with gesture recognizers (more code, no gain for a handful
  of boxes); a permanent draw-on-preview mode for the blur tool (would steal drags from the
  camera bubble when the inspector switches tools); a separate colour picker with its own
  screen sampling (needs screen capture the app does not otherwise do).
- **Consequences:** The overlay is mounted on the preview by one modifier in EditorScreen (at
  both the compact and regular preview), and the compact tool sheet now takes the debug launch
  style (`.launchStyle(app.launch)`, as every other sheet does) so `-scTextSize xxxl`
  screenshots and audits reach the panels. Debug builds expose an `m5-state` accessibility
  element with the text, blur and mark state for UI tests.
