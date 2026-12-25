//! "Find Text to Hide" (desktop engine/app/src/sensitive.rs, ADR-113); the search is
//! `sc_decode::sensitive`.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use sc_platform::TextReader;
use serde_json::{Value, json};

use crate::engine::{Engine, Reply};

static BUSY: AtomicBool = AtomicBool::new(false);
static STOP: AtomicBool = AtomicBool::new(false);
const TELL_EVERY: Duration = Duration::from_millis(200);

pub fn reader() -> Option<Arc<dyn TextReader>> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return Some(sc_av_apple::text::text_reader());
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    None
}

struct Busy;

impl Drop for Busy {
    fn drop(&mut self) {
        BUSY.store(false, Ordering::SeqCst);
    }
}

impl Engine {
    pub(crate) fn sensitive_find(&self) -> Reply {
        let reader = reader().ok_or("This device can't read the text in a picture.")?;
        let (id, dir, project, doc) = self.with_session(|s| {
            let doc = s.history.doc().clone();
            Ok((s.id, s.dir.clone(), s.project.clone(), doc))
        })?;
        if BUSY.swap(true, Ordering::SeqCst) {
            return Err("Already looking. Wait for it to finish.".into());
        }
        let _busy = Busy;
        STOP.store(false, Ordering::SeqCst);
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
                let going = || !STOP.load(Ordering::SeqCst) && self.editor_id() == Some(id);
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
        STOP.store(true, Ordering::SeqCst);
        Ok(Value::Null)
    }
}
