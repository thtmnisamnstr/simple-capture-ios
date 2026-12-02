## ADR-XXX: Panel edits go through one ordered stream, and slider drags seal on lift

- **Status:** Proposed (2026-12-02, layer 3 stream m4). Fills in docs/PLAN.md M4 ("drags
  coalesce into one undo step") for SwiftUI sliders and gestures.
- **Context:** SwiftUI calls a slider's binding on every movement. `EditorModel.send` awaits the
  engine actor, so firing one `Task` per change can reorder edits and queue hundreds of requests.
  The desktop sends slider edits with a coalescing key (`cam-size`, `gain-<track>`, `focus-x`, …)
  and never seals them, so two separate drags of the same slider merge into one undo step there.
- **Evidence:** `EditStreamTests` (order, latest-wins per key, seal after what was queued, ops
  built at send time); the engine tests undo each control in one step.
- **Decision:** Each panel and the bubble overlay own an `EditStream`
  (app/Sources/Editor/Camera/EditStream.swift). Edits are sent one at a time in order; a waiting
  edit with the same coalescing key is replaced by the newer one; each op is built when it is
  sent, from the document as it is then (so a toggle after a slider drag keeps the new size).
  Slider drags (`EditSlider`) call `end()` when the finger lifts, which seals the run: each drag is
  its own undo step. The keys are the desktop's.
- **Alternatives:** One `Task` per change (unordered, floods the actor); debouncing (laggy
  preview); the desktop's never-sealed sliders (two drags would undo together).
- **Consequences:** VoiceOver slider adjustments (no editing end) still coalesce with each other
  until another edit; harmless.
