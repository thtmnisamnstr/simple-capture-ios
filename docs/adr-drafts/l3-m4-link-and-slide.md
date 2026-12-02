## ADR-XXX: Link, unlink and slide live in the Camera panel

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4.1 ("unlink the
  camera track and slide its clips").
- **Context:** The desktop puts a chain button between the Screen and Camera lanes of its timeline
  (Timeline.svelte `onlink`) and slides an unlinked camera clip by dragging it. The phone timeline
  already slides unlinked clips by dragging (TimelineView, layer 2) but has no chain button, and
  the timeline belongs to another stream. A drag is also not reachable with VoiceOver or Switch
  Control.
- **Evidence:** Engine test `unlinkSlideAndLinkAgain`; UI test `testUnlinkSlideAndUndo`.
- **Decision:** The Camera panel has a "Follow the Screen" switch (`set_linked`, with the
  desktop's notices in the status line) and, while unlinked with one camera clip selected, four
  buttons that slide it by −1 s, −1 frame, +1 frame and +1 s (`slide_clip`; Rust stops it at its
  neighbours and at zero). Dragging on the timeline still works as before.
- **Alternatives:** A chain button on the timeline (the integrator may still add one; the panel
  switch does not conflict); timeline-only sliding (not accessible).
- **Consequences:** Frame-accurate sync fixes are possible without a drag.
