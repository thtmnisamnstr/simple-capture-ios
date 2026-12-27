//! Text to speech in the editor (ADR-116; desktop engine/app/src/editor_speech.rs). While the
//! Speech sheet is open the voice model stays open too, and each sentence is made when it is first
//! listened to; adding the speech then makes only what is missing.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use sc_core::captions::{caption_added_speech, caption_speech, speech_status, uncaption_speech};
use sc_core::edit::markers_on_timeline;
use sc_core::speech::Speech;
use sc_core::takes::{SpeechPlace, join_speech};
use sc_export::sound;
use sc_platform::Error;
use sc_voice::{Asked, Talker};
use serde_json::{Value, json};

use crate::editor::{Gone, Session};
use crate::editor_add::writers;
use crate::engine::{Engine, Reply, arg, lock, opt_arg as opt};

/// The error of an adding that was stopped, which nobody has to be told.
const STOPPED: &str = "stopped";
const PROGRESS_EVERY: Duration = Duration::from_millis(100);
/// How many sentences are kept as files: one plays while the next is made.
const HEARD_KEPT: u64 = 4;

#[derive(Default)]
pub struct SpeechHost {
    talker: Mutex<Option<Talker>>,
    /// What is being made; another in its place stops it.
    making: Mutex<Gone>,
    next: AtomicU64,
    rest_wanted: AtomicBool,
}

impl SpeechHost {
    fn with_talker<T>(&self, f: impl FnOnce(&mut Talker) -> T) -> T {
        let said = {
            let mut t = lock(&self.talker);
            f(t.get_or_insert_with(|| Talker::new(&sc_voice::files_dir())))
        };
        if self.rest_wanted.load(Ordering::SeqCst) {
            self.rest();
        }
        said
    }

    /// Lets go of the voice's memory: now, or once the sentence that is being made is done.
    pub fn rest(&self) {
        self.rest_wanted.store(true, Ordering::SeqCst);
        if let Ok(mut t) = self.talker.try_lock() {
            self.rest_wanted.store(false, Ordering::SeqCst);
            if let Some(t) = t.as_mut() {
                t.rest();
            }
        }
    }

    /// Stops what is being made and says when the next should stop.
    fn stop(&self) -> Arc<AtomicBool> {
        let mut m = lock(&self.making);
        *m = Gone::default();
        m.0.clone()
    }

    fn close(&self) {
        self.stop();
        self.rest();
    }
}

fn heard_name(n: u64) -> String {
    format!("speech-{}.wav", n % HEARD_KEPT)
}

/// The times of the markers from `at` on.
fn markers_from(s: &Session, at: i64) -> Vec<i64> {
    let doc = s.history.doc();
    let shown = markers_on_timeline(&doc.edl, &doc.markers);
    let mut at: Vec<i64> = shown.iter().map(|m| m.tl_ns).filter(|t| *t >= at).collect();
    at.sort_unstable();
    at
}

impl Engine {
    pub(crate) fn editor_speech(self: &Arc<Self>, action: &str, args: &Value) -> Reply {
        let host = &self.editor.speech;
        match action {
            "speech_voices" => {
                let ready = host.with_talker(|t| t.is_ready());
                Ok(json!({ "ready": ready, "voices": sc_voice::voices() }))
            }
            "speech_look" => Ok(json!(arg::<Asked>(args, "asked")?.look()?)),
            "speech_listen" => self.speech_listen(&arg(args, "asked")?, arg(args, "line")?),
            "speech_stop" => {
                host.stop();
                Ok(Value::Null)
            }
            "speech_close" => {
                self.close_speech();
                Ok(Value::Null)
            }
            "speech_add" => {
                let added = self.speech_add(args);
                self.close_speech();
                match added {
                    Err(e) if e == STOPPED => Ok(Value::Null),
                    other => other,
                }
            }
            "speech_status" => {
                self.with_session(|s| Ok(speech_status(&s.project, s.history.doc())))
            }
            "speech_caption" => {
                self.speech_captions(|s| caption_speech(&mut s.history, &s.limits, &s.project))
            }
            "speech_uncaption" => {
                self.speech_captions(|s| uncaption_speech(&mut s.history, &s.limits))
            }
            other => Err(format!("unknown editor action {other:?}")),
        }
    }

    pub(crate) fn close_speech(&self) {
        self.editor.speech.close();
        for n in 0..HEARD_KEPT {
            let _ = std::fs::remove_file(self.effect_file(&heard_name(n)));
        }
    }

    /// The file with the sentence's sound; null when it was stopped.
    fn speech_listen(&self, asked: &Asked, line: usize) -> Reply {
        let host = &self.editor.speech;
        let stop = host.stop();
        let stopped = || stop.load(Ordering::SeqCst);
        match host.with_talker(|t| t.listen(asked, line, &stopped))? {
            Some(wav) => {
                let n = host.next.fetch_add(1, Ordering::Relaxed);
                self.put(&heard_name(n), &wav)
            }
            None => Ok(Value::Null),
        }
    }

    /// Adds the speech at the playhead, its first sentences at the markers from there on with
    /// `at_markers`, or in place of the speech `instead`.
    fn speech_add(self: &Arc<Self>, args: &Value) -> Reply {
        let asked: Asked = arg(args, "asked")?;
        let instead: Option<String> = opt(args, "instead")?;
        let at_markers = opt(args, "at_markers")?.unwrap_or(false);
        let captions = opt(args, "captions")?.unwrap_or(false);
        let stop = self.editor.speech.stop();
        let (at, starts) = self.with_session(|s| {
            let starts = if at_markers {
                markers_from(s, s.playhead)
            } else {
                Vec::new()
            };
            Ok((s.playhead, starts))
        })?;
        if at_markers && starts.is_empty() {
            return Err("There is no marker at the playhead or after it.".into());
        }
        let made: Mutex<Option<Speech>> = Mutex::new(None);
        let mut told = Instant::now();
        let mut progress = |fraction: f64| {
            if told.elapsed() >= PROGRESS_EVERY {
                told = Instant::now();
                self.emit("speech-progress", json!({ "fraction": fraction }));
            }
        };
        let added = self.add_made(
            Some(at),
            |out, gone| {
                let stopped = || stop.load(Ordering::SeqCst) || gone.load(Ordering::SeqCst);
                let host = &self.editor.speech;
                let said = host.with_talker(|t| t.speech(&asked, &mut progress, &stopped));
                let (speech, samples) = said
                    .map_err(Error::Other)?
                    .ok_or_else(|| Error::Other(STOPPED.into()))?;
                *lock(&made) = Some(speech);
                sound::from_samples(&*writers(), &samples, out, gone)
            },
            |s, dir, sound, at| {
                let speech = lock(&made).take();
                let speech = speech.ok_or_else(|| {
                    sc_core::Error::Invalid("There is nothing to say in this text.".into())
                })?;
                let place = match &instead {
                    Some(track) => SpeechPlace::Instead(track),
                    None => SpeechPlace::At {
                        at_tl_ns: at,
                        starts: &starts,
                    },
                };
                let (doc, len) = (s.history.doc(), s.limits.rec_len_ns);
                join_speech(&s.project, doc, len, dir, sound, &speech, place)
            },
        )?;
        let changed = self.with_session(|s| {
            let now = caption_added_speech(&mut s.history, &s.limits, &s.project, captions)?;
            self.after_captions(s, now);
            Ok(now)
        })?;
        if !changed {
            return Ok(added);
        }
        self.added(added["added"].clone())
    }

    fn speech_captions(
        self: &Arc<Self>,
        change: impl FnOnce(&mut Session) -> Result<(usize, bool), String>,
    ) -> Reply {
        self.with_session(|s| {
            let (count, changed) = change(s)?;
            let mut v = self.after_captions(s, changed);
            v["count"] = json!(count);
            Ok(v)
        })
    }
}
