//! Captions in the editor (docs/PLAN.md M10.1 and G.7). Swift asks `captions_audio` for a 16 kHz
//! mono 16-bit WAV of one track in recording time, runs `SCSpeech.Transcriber` on it and hands
//! the transcript to `captions_apply`. The track choice, WAV, cache and caption items are the
//! Mac's, in `sc_core::captions` and `sc_decode::speech` (desktop ADR-090); recognition is the
//! phone's Speech framework.

use std::sync::Mutex;

use sc_core::captions::{
    self as shared, Transcript, apply_cached, apply_transcript, remove_all, resolve_track,
    save_transcript, track_name, wav_path,
};
use sc_decode::speech::{SAMPLE_RATE, write_wav};
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, lock, opt_arg as opt};

static WRITING: Mutex<()> = Mutex::new(());

impl Engine {
    pub fn editor_captions(&self, action: &str, args: &Value) -> Reply {
        match action {
            "captions_status" => self.captions_status(),
            "captions_audio" => self.captions_audio(opt::<String>(args, "track")?.as_deref()),
            "captions_apply" => self.captions_apply(
                opt::<Transcript>(args, "transcript")?,
                opt::<String>(args, "locale")?,
                opt::<String>(args, "track")?.as_deref(),
            ),
            "captions_remove" => self.captions_remove(),
            other => Err(format!("unknown editor action {other:?}")),
        }
    }

    fn captions_status(&self) -> Reply {
        self.with_session(|s| Ok(shared::status(&s.dir, &s.project, s.history.doc())))
    }

    fn captions_audio(&self, track: Option<&str>) -> Reply {
        let (dir, project, len) =
            self.with_session(|s| Ok((s.dir.clone(), s.project.clone(), s.limits.rec_len_ns)))?;
        let track = resolve_track(&project, track)?;
        let _one = lock(&WRITING);
        let path = write_wav(self.decoder.clone(), &dir, &project, track, len)?;
        Ok(json!({
            "path": path,
            "track": track_name(track),
            "sample_rate": SAMPLE_RATE,
            "duration_ns": len,
        }))
    }

    /// From `transcript` (then cached, and its WAV deleted) or, without one, from the transcript
    /// cached for `locale`.
    fn captions_apply(
        &self,
        transcript: Option<Transcript>,
        locale: Option<String>,
        track: Option<&str>,
    ) -> Reply {
        let (dir, project) = self.with_session(|s| Ok((s.dir.clone(), s.project.clone())))?;
        let track = resolve_track(&project, track)?;
        let (transcript, locale) = match transcript {
            Some(t) => {
                save_transcript(&dir, track, &t)?;
                let _ = std::fs::remove_file(wav_path(&dir, track));
                let l = t.locale.clone();
                (Some(t), l)
            }
            None => (
                None,
                locale.ok_or("missing argument \"transcript\" or \"locale\"")?,
            ),
        };
        self.with_session(|s| {
            let (count, changed) = match &transcript {
                Some(t) => apply_transcript(&mut s.history, &s.limits, track, t)?,
                None => apply_cached(&mut s.history, &s.limits, &dir, track, &locale)?,
            };
            let mut v = self.after_captions(s, changed);
            v["count"] = json!(count);
            v["locale"] = json!(locale);
            v["track"] = json!(track_name(track));
            Ok(v)
        })
    }

    fn captions_remove(&self) -> Reply {
        self.with_session(|s| {
            let (removed, changed) = remove_all(&mut s.history, &s.limits)?;
            let mut v = self.after_captions(s, changed);
            v["removed"] = json!(removed);
            Ok(v)
        })
    }

    fn after_captions(&self, s: &mut crate::editor::Session, changed: bool) -> Value {
        if changed {
            self.doc_changed(s)
        } else {
            json!({ "revision": s.history.revision() })
        }
    }
}
