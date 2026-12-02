## ADR-XXX: Shape of the `engine-log` event, and how the event hub delivers

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (it names `engine-log` but no
  payload) and D.5 ("Talking to Rust").
- **Context:** The desktop has no `engine-log` event. Events arrive on Rust threads and must reach
  SwiftUI on the main actor in the order Rust sent them.
- **Decision:** `engine-log` carries `{"level":"error|warn|info|debug|trace","target":"…",
  "message":"…"}`. Swift decodes it leniently: every key is optional, a bare JSON string is
  accepted as the message, and extra keys are ignored, so a change in the Rust log format never
  drops a line. `EngineEventHub` is a `@MainActor` class with a `nonisolated post(name:json:)`
  (it also conforms to the generated `EngineEvents`, so it is passed straight to `Engine.new`).
  `post` decodes on the calling Rust thread and hops with `DispatchQueue.main.async`, which is
  FIFO, so delivery order matches send order. Subscribers use `subscribe { … }` (closure; cancel
  the returned subscription) or `events()` (AsyncStream). A payload that does not decode is
  logged with `os.Logger`, counted in `undecodable`, and not delivered. An unknown event name is
  delivered as `.other(name:payload:)`. `EngineEventHub.shared` is the app's instance.
- **Alternatives:** `Task { @MainActor in … }` per event (ordering not guaranteed); decoding on
  the main actor (adds JSON work to the UI thread for every `editor-frame`).
- **Consequences:** Rust's `events.rs` should emit `engine-log` in this shape. Anything else
  still decodes, but the level shows as `info`.
