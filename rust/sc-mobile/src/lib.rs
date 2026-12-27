//! The simple-capture engine for the iPhone and iPad app: the desktop session layer with Tauri
//! removed (docs/PLAN.md D.4), exported to Swift through UniFFI.

uniffi::setup_scaffolding!();

pub mod error;
pub mod events;

// Ownership while the port is in progress (docs/STATUS.md): the session layer
// (engine, editor*, library, exports, sink) and the recording/export layer
// (assemble, export_run) are written in parallel against docs/PLAN.md G.1 and G.2.
pub mod assemble;
pub mod captions;
pub mod cloud;
pub mod editor;
pub mod editor_add;
mod editor_effects;
pub mod editor_media;
pub mod editor_render;
mod editor_speech;
pub mod engine;
pub mod export_run;
pub mod export_separate;
pub mod exports;
pub mod lab;
pub mod library;
pub mod recently_deleted;
pub mod sensitive;
pub mod sink;
#[cfg(debug_assertions)]
pub mod store_demo;

pub use editor::EditorSession;
pub use engine::{Engine, EngineConfig};
pub use error::{ScError, ScResult};
pub use events::EngineEvents;
