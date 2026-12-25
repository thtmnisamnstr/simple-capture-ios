//! "Find Text to Hide" (desktop engine/app/src/sensitive.rs, ADR-113); the search is
//! `sc_decode::sensitive`.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use sc_platform::TextReader;
use serde_json::{Value, json};

use crate::engine::{Engine, Reply};

/// The number of the search that is wanted: a new one, or Cancel, ends the one before.
static WANTED: AtomicU64 = AtomicU64::new(0);
static ONE_AT_A_TIME: Mutex<()> = Mutex::new(());
const TELL_EVERY: Duration = Duration::from_millis(200);

pub fn reader() -> Option<Arc<dyn TextReader>> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return Some(sc_av_apple::text::text_reader());
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    None
}

impl Engine {
    pub(crate) fn sensitive_find(&self) -> Reply {
        let reader = reader().ok_or("This device can't read the text in a picture.")?;
        let (id, dir, project, doc) = self.with_session(|s| {
            let doc = s.history.doc().clone();
            Ok((s.id, s.dir.clone(), s.project.clone(), doc))
        })?;
        let mine = WANTED.fetch_add(1, Ordering::SeqCst) + 1;
        let _one = ONE_AT_A_TIME.lock().unwrap_or_else(PoisonError::into_inner);
        let mut told: Option<Instant> = None;
        let found = sc_decode::sensitive::scan(
            &project,
            &doc,
            &dir,
            self.decoder.clone(),
            &*reader,
            &mut |fraction| {
                if told.is_none_or(|t| t.elapsed() >= TELL_EVERY) {
                    told = Some(Instant::now());
                    self.emit("sensitive-progress", json!({ "fraction": fraction }));
                }
                let going =
                    || WANTED.load(Ordering::SeqCst) == mine && self.editor_id() == Some(id);
                // iOS takes the video decoder away from an app in the background.
                while going() && !self.is_active() {
                    std::thread::sleep(TELL_EVERY);
                }
                going()
            },
        );
        Ok(json!(found?))
    }

    pub(crate) fn sensitive_stop(&self) -> Reply {
        WANTED.fetch_add(1, Ordering::SeqCst);
        Ok(Value::Null)
    }
}
