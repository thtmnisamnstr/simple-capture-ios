//! Events from Rust to Swift (docs/PLAN.md G.2). Rust calls `on_event` from its own threads; the
//! Swift side only decodes the JSON and hops to the main actor, never calling back into the engine.

/// Implemented in Swift. `name` uses the desktop event names (`editor-doc`, `editor-playhead`,
/// `editor-frame`, `editor-media`, `export-state`, `export-progress`, `library-changed`,
/// `engine-log`); `json` is the desktop payload.
#[uniffi::export(with_foreign)]
pub trait EngineEvents: Send + Sync {
    fn on_event(&self, name: String, json: String);
}
