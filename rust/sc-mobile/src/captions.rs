//! Captions in the editor (docs/PLAN.md M10.1 and G.7). Swift asks `captions_audio` for a 16 kHz
//! mono 16-bit WAV of one track in recording time, runs `SCSpeech.Transcriber` on it and hands
//! the transcript to `captions_apply`. The track choice, WAV, cache and caption items are the
//! Mac's, in `sc_core::captions` and `sc_decode::speech` (desktop ADR-090); recognition is the
//! phone's Speech framework.

use std::path::PathBuf;
use std::sync::Mutex;

use sc_core::captions::{
    self as shared, Transcript, apply_cached, apply_to_new, apply_transcript, caption_closed,
    remove_all, resolve_track, save_transcript, track_name, uncaptioned_track, wav_path,
};
use sc_core::edit::Limits;
use sc_core::folder::ProjectLock;
use sc_core::project::ProjectV1;
use sc_core::takes::timeline_doc;
use sc_decode::speech::{SAMPLE_RATE, write_wav};
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, arg, lock, opt_arg as opt};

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

    /// The new recording's folder now: it may have been renamed since it was saved.
    fn new_recording(&self, args: &Value) -> Result<Option<PathBuf>, String> {
        let id: String = arg(args, "project_id")?;
        Ok(std::fs::read_dir(self.projects_dir())
            .map_err(|e| e.to_string())?
            .flatten()
            .map(|e| e.path())
            .find(|d| {
                sc_core::folder::is_project_dir(d) && ProjectV1::load(d).is_ok_and(|p| p.id == id)
            }))
    }

    /// The sound to caption a new recording from (desktop ADR-098); null when it was deleted, has
    /// none, or was captioned before. Changes no engine state, so it may run beside other calls.
    pub fn new_captions_audio(&self, args: &Value) -> Reply {
        let Some(dir) = self.new_recording(args)? else {
            return Ok(Value::Null);
        };
        let p = ProjectV1::load(&dir).map_err(|e| e.to_string())?;
        let Some(track) = uncaptioned_track(&p) else {
            return Ok(Value::Null);
        };
        let len = Limits::for_project(&p, &timeline_doc(&p)).rec_len_ns;
        let _one = lock(&WRITING);
        let path = write_wav(self.decoder.clone(), &dir, &p, track, len)?;
        Ok(json!({
            "path": path,
            "track": track_name(track),
            "sample_rate": SAMPLE_RATE,
            "duration_ns": len,
        }))
    }

    /// Puts the captions in the open editor as one undo step, else in the project's file.
    /// `waiting` while the recording is exported or a camera is recorded for it.
    pub fn new_captions_apply(&self, args: &Value) -> Reply {
        let Some(dir) = self.new_recording(args)? else {
            return Ok(json!({ "waiting": false, "count": 0, "dir": null }));
        };
        let t: Transcript = arg(args, "transcript")?;
        let name: String = arg(args, "track")?;
        let track = resolve_track(
            &ProjectV1::load(&dir).map_err(|e| e.to_string())?,
            Some(&name),
        )?;
        let open = self.editor_dir().as_deref() == Some(dir.as_path());
        if !open && (self.is_exporting(&dir) || ProjectLock::acquire(&dir).is_err()) {
            return Ok(json!({ "waiting": true, "count": 0, "dir": dir }));
        }
        save_transcript(&dir, track, &t)?;
        let _ = std::fs::remove_file(wav_path(&dir, track));
        let count = if open {
            self.with_session(|s| {
                let (count, changed) = apply_to_new(&mut s.history, &s.limits, track, &t)?;
                if changed {
                    self.doc_changed(s);
                }
                Ok(count)
            })?
        } else {
            caption_closed(&dir, track, &t)?
        };
        if count > 0 && !open {
            self.emit("library-changed", json!({}));
        }
        Ok(json!({ "waiting": false, "count": count, "dir": dir }))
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
