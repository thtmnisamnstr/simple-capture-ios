## ADR-XXX: Timeline touch interaction rules

- **Status:** Proposed (timeline stream, 2026-12-01)
- **Context:** docs/PLAN.md D.8 and M3.2 say to port the pixel/time maths and snapping from
  `engine/ui/src/lib/editor.ts` and to handle pan, pinch, tap, long-press and drag in one custom
  `UIView`. The desktop timeline (`engine/ui/src/components/editor/Timeline.svelte`) is built for a
  mouse: any clip edge is a trim handle 8 px wide, a press on a clip starts a move, the wheel
  scrolls, and snapping uses an 8 px radius. A finger is far less precise, and a one-finger drag on
  a touch screen has to scroll.
- **Evidence:** Timeline.svelte `onEdgeDown` (8 px `.edge` spans), `snapped()` (`8 / pxPerSec`),
  `onClipDown` (press-and-drag moves), `onwheel` (Ctrl/⌘-wheel zoom about the pointer);
  docs/PLAN.md D.8 rule "hit targets are at least 44 by 44 points".
- **Decision:**
  - Every formula is ported unchanged into `TimelineMath` (Int64 nanoseconds; `Math.floor` and
    `Math.round` reproduced with `floorDiv`/`roundDiv`/`jsRound`). `wholeNs` is not ported: all
    times are `Int64` already.
  - One-finger drag scrolls (with deceleration), unless it starts on the ruler or within 12 points
    of the playhead (scrub), on an edge of a selected clip (trim), or on a selected text or blur
    item (move or retime it). A scrub does not snap to the playhead: the editor echoes each scrub
    position back as the playhead, and snapping to it would hold the playhead still and tick the
    haptic on every step.
  - Only a selected clip's edges trim. Each edge grabs touches 22 points inside and 22 outside it
    (at most a third of the clip's width inside), so the target is 44 points wide; drawn handles
    and a check badge show what is selected.
  - Touch targets are at least 44 by 44 points (D.8): text and blur rows and sound lanes are 44
    points tall (rows grow further with Dynamic Type), the drawn bar is 4 points shorter and the
    hit band covers the whole row. An item drawn narrower than 44 points still takes touches
    44 points wide around its centre when no other item is under the finger, and VoiceOver uses
    that 44-point rectangle as its frame. The desktop's 26 and 30 px rows do not carry over.
  - Reordering is long-press (0.35 s) then drag, as the plan says; with the screen and camera
    unlinked the same gesture slides the clip (`slide_clip`), as the desktop drag does. The long
    press only begins on the body of a clip, sound, text or blur item; on the ruler, near the
    playhead, on an empty lane or on a selected item's edge it fails, so a held drag there still
    scrubs, scrolls or trims.
  - Thumbnails: the view asks its `thumbnail` closure at most once per index of a thumbnail set
    and keeps the image (an `NSCache`). The closure runs on the main thread while drawing, so it
    must return images already decoded in memory; the editor decodes thumbnail PNGs off the main
    thread and adds their indices to `TimelineThumbs.ready`.
  - The snap radius is 12 points rather than 8 px. A trim does not snap back onto the dragged
    edge's own starting position (the desktop includes it; with a finger it feels sticky). Each
    time a drag lands on a new snap target the view plays a `UISelectionFeedbackGenerator` tick.
  - Tap selects (⌘ or ⇧ with a hardware pointer toggles) and, on a clip or empty lane, seeks, like
    a desktop click. Pinch zooms about the centre of the fingers, clamped to the desktop's 2...600
    points per second.
  - VoiceOver: the playhead is adjustable by one ruler step; clips offer "Move earlier", "Move
    later" and "Trim start/end to playhead" custom actions, so no edit needs a drag.
- **Alternatives:** Desktop rules verbatim (8 px edges on every clip, press-drag to move): edges
  too small to hit and moves started by accident while scrolling. A `UIScrollView` for scrolling:
  ruled out by D.8.
- **Consequences:** Trimming takes two steps on touch (select, then drag an edge). The maths and its
  tests stay identical to the desktop, so a future desktop change ports line by line.
