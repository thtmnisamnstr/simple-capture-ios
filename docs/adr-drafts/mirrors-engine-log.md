## ADR-XXX: Shape of the `engine-log` event, and how the event hub delivers

- **Status:** Proposed (2026-12-01). Fills in docs/PLAN.md G.2 (it names `engine-log` but no
  payload) and D.5 ("Talking to Rust").
- **Context:** The desktop has no `engine-log` event. Events arrive on Rust threads and must reach
  SwiftUI on the main actor in the order Rust sent them.
- **Evidence:** engine/app/src emits no `engine-log`; `git show main:app/Sources/Bridge/EngineClient.swift`
  builds `Engine(cfg: cfg, events: sink)`; a review run showed an `AsyncStream` whose continuation
  the hub keeps does not terminate after `break` (`yield` still enqueued 255 slots). The tests
  `asyncStreamReceivesEvents`, `returningFromTheLoopUnregistersTheStream`,
  `cancellingTheConsumerUnregistersTheStream` and `droppedStreamThatWasNeverIteratedUnregisters`
  pin the fix.
- **Decision:** `engine-log` carries `{"level":"error|warn|info|debug|trace","target":"…",
  "message":"…"}`. Swift decodes it leniently: every key is optional, a bare JSON string is
  accepted as the message, and extra keys are ignored, so a change in the Rust log format never
  drops a line. `EngineEventHub` is a `@MainActor` class with a `nonisolated post(name:json:)`.
  It does not conform to the generated `EngineEvents`: the app shell (commit c404f48) already
  passes `EngineEventSink` (app/Sources/Bridge) to `Engine(cfg:events:)`, so the sink stays the
  one FFI entry point and EngineClient wires it once with
  `sink.subscribe { EngineEventHub.shared.post(name: $0, json: $1) }`.
  `post` decodes on the calling Rust thread and hops with `DispatchQueue.main.async`, which is
  FIFO, so delivery order matches send order. Subscribers use `subscribe { … }` (closure; cancel
  the returned subscription) or `events()` (an `EngineEventStream`: an AsyncSequence whose
  iterator holds a lease, so leaving the loop with `break`/`return` or cancelling the consuming
  task unregisters it; the hub never keeps a finished consumer's buffer alive). A payload that does not decode is
  logged with `os.Logger`, counted in `undecodable`, and not delivered. An unknown event name is
  delivered as `.other(name:payload:)`. `EngineEventHub.shared` is the app's instance.
- **Alternatives:** `Task { @MainActor in … }` per event (ordering not guaranteed); decoding on
  the main actor (adds JSON work to the UI thread for every `editor-frame`); the hub conforming
  to `EngineEvents` itself and replacing `EngineEventSink` (two entry points during the merge;
  the sink's raw subscribers would go silent); returning a plain `AsyncStream` (the hub's
  retained continuation keeps it alive after `break`, so it buffers up to 256 events forever).
- **Consequences:** Rust's `events.rs` should emit `engine-log` in this shape. Anything else
  still decodes, but the level shows as `info`.
