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
pub mod editor_media;
pub mod editor_render;
pub mod engine;
pub mod export_run;
pub mod exports;
pub mod lab;
pub mod library;
pub mod recently_deleted;
pub mod sensitive;
pub mod sink;
#[cfg(debug_assertions)]
pub mod store_demo;

use std::sync::{Arc, Mutex};

pub use editor::EditorSession;
pub use engine::{Engine, EngineConfig};
pub use error::{ScError, ScResult};
pub use events::EngineEvents;

/// The engine crate version this library was built from.
#[uniffi::export]
pub fn engine_version() -> String {
    format!("sc-mobile {}", env!("CARGO_PKG_VERSION"))
}

/// Spike S4: an object with a method, so the Swift side proves object lifetimes work.
#[derive(Debug, Default, uniffi::Object)]
pub struct Counter {
    n: Mutex<u64>,
}

#[uniffi::export]
impl Counter {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Counter::default())
    }

    /// Adds one and returns the new value.
    pub fn bump(&self) -> u64 {
        let mut n = self.n.lock().unwrap_or_else(|e| e.into_inner());
        *n += 1;
        *n
    }
}

/// Spike S4: calls the foreign callback from a thread Rust spawns.
#[uniffi::export]
pub fn ping_from_thread(events: Arc<dyn EngineEvents>) {
    std::thread::spawn(move || events.on_event("ping".into(), "{\"from\":\"rust\"}".into()));
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Probe(std::sync::mpsc::Sender<(String, String)>);
    impl EngineEvents for Probe {
        fn on_event(&self, name: String, json: String) {
            let _ = self.0.send((name, json));
        }
    }

    #[test]
    fn version_names_the_crate() {
        assert!(engine_version().starts_with("sc-mobile "));
    }

    #[test]
    fn counter_counts() {
        let c = Counter::new();
        assert_eq!(c.bump(), 1);
        assert_eq!(c.bump(), 2);
    }

    #[test]
    fn ping_arrives_from_another_thread() {
        let (tx, rx) = std::sync::mpsc::channel();
        ping_from_thread(Arc::new(Probe(tx)));
        let (name, json) = rx
            .recv_timeout(std::time::Duration::from_secs(5))
            .expect("ping");
        assert_eq!(name, "ping");
        assert!(json.contains("rust"));
    }
}
