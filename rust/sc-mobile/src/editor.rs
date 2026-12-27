//! The editor's session (desktop engine/app/src/editor.rs): one open project, its undo
//! history, the clipboard, the playhead and playback, and autosave. Swift sends `call`s; the
//! session answers with the document and emits `editor-doc` and `editor-playhead` events.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use sc_core::edit::{
    Clipboard, Doc, EditOp, History, Limits, copy_clips, copy_range, markers_on_timeline,
};
use sc_core::project::MAX_BACKGROUND_BYTES;
use sc_core::project::{ProjectState, ProjectV1, Track, TrackKind};
use sc_core::takes::{Joined, join_take, join_voice};
use sc_export::settings::ExportSettings;
use sc_geometry::SizePx;
use serde::Deserialize;
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, arg, lock, opt_arg as opt};
use crate::error::{ScError, ScResult};
use crate::export_run::{ExportRun, ExportStart};
use crate::export_separate::SeparateExport;

pub const AUTOSAVE_AFTER: Duration = Duration::from_millis(400);
/// Saves run one at a time so an older revision never lands after a newer one.
static SAVING: Mutex<()> = Mutex::new(());
/// How long `set_active(false)`, `attach_layer` and `detach_layer` wait for the render thread.
const HANDSHAKE: Duration = Duration::from_secs(5);

/// The editor refuses a project whose track files are not all there.
fn missing_files_error(p: &ProjectV1, dir: &Path) -> Result<(), String> {
    let missing = p.missing_files(dir);
    if missing.is_empty() {
        Ok(())
    } else {
        Err(format!(
            "This recording is missing files: {}",
            missing.join(", ")
        ))
    }
}

pub struct Session {
    pub id: u64,
    pub dir: PathBuf,
    pub project: Arc<ProjectV1>,
    pub history: History,
    pub limits: Limits,
    pub clipboard: Clipboard,
    pub playhead: i64,
    pub playing: bool,
    pub saved_rev: u64,
    pub changed_at: Option<Instant>,
    pub fps: u32,
    pub opened_at: Instant,
    pub first_frame_ms: Option<u64>,
    pub retitled: bool,
    /// `project` has something the file on disk does not: a take or a title.
    pub unsaved: bool,
    pub loudness: Option<Arc<Loudness>>,
    pub gone: Gone,
}

/// Set once the session it belongs to has ended, so work for it stops.
#[derive(Default)]
pub struct Gone(pub Arc<AtomicBool>);

impl Drop for Gone {
    fn drop(&mut self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

/// Per-10 ms loudness of the tracks that are heard, kept while the editor has the project open.
pub struct Loudness {
    tracks: Vec<String>,
    db: Vec<f32>,
}

impl Session {
    pub fn duration(&self) -> i64 {
        self.history.doc().duration()
    }
}

/// The last save of a session that has left the editor.
fn save_closed(s: &Session) {
    let _one_at_a_time = lock(&SAVING);
    if s.history.revision() == s.saved_rev && !s.unsaved {
        return;
    }
    let mut p = (*s.project).clone();
    s.history.doc().apply_to(&mut p);
    if let Err(e) = p.save(&s.dir) {
        tracing::warn!(dir = %s.dir.display(), "save on close: {e}");
    }
}

/// The `CAMetalLayer` Swift attached, in drawable pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LayerReq {
    pub ptr: usize,
    pub size: SizePx,
}

/// Requests to the render thread and its answers, guarded by `EditorHost::layer`.
#[derive(Debug, Default)]
pub struct LayerState {
    pub want: Option<LayerReq>,
    /// Bumped by attach and detach; `applied` is the newest one the render thread has acted on.
    pub serial: u64,
    pub applied: u64,
    /// The `serial` the render thread has read `want` for. From then on it may be making a
    /// surface from that pointer, so an attach that times out must not withdraw it.
    pub taking: u64,
    pub error: Option<String>,
    pub parked: bool,
    /// Bumped by `set_active(false)`; the render thread copies it into `park_ack` when it
    /// parks, so each call waits for a park that happened after it asked.
    pub park_req: u64,
    pub park_ack: u64,
    pub alive: bool,
}

#[derive(Default)]
pub struct EditorHost {
    pub session: Mutex<Option<Session>>,
    pub wake: Condvar,
    pub playback: Mutex<Option<sc_player::output::Playback>>,
    pub frames: AtomicU64,
    next_id: AtomicU64,
    scan: Mutex<()>,
    pub layer: Mutex<LayerState>,
    pub ack: Condvar,
    /// Held around every GPU render outside the render thread (thumbnails, posters).
    pub gpu: Mutex<()>,
    /// Every request that a sleeping render thread must not miss bumps this.
    pub epoch: AtomicU64,
    pub trim: AtomicBool,
    /// How many times the render thread has opened the preview's decoders.
    pub preview_opens: AtomicU64,
    pub(crate) speech: crate::editor_speech::SpeechHost,
}

impl EditorHost {
    pub fn poke(&self) {
        self.epoch.fetch_add(1, Ordering::SeqCst);
        self.wake.notify_all();
    }

    /// `poke` from a caller that does not hold the session lock; no wake-up can be lost.
    pub fn kick(&self) {
        self.epoch.fetch_add(1, Ordering::SeqCst);
        let _g = lock(&self.session);
        self.wake.notify_all();
    }

    /// Waits until `done` holds for the layer state, or `HANDSHAKE` passes. False on timeout.
    fn await_layer(&self, done: impl Fn(&LayerState) -> bool) -> bool {
        let deadline = Instant::now() + HANDSHAKE;
        let mut g = lock(&self.layer);
        while !done(&g) {
            let now = Instant::now();
            if now >= deadline || !g.alive {
                return done(&g);
            }
            g = self
                .ack
                .wait_timeout(g, deadline - now)
                .unwrap_or_else(|p| p.into_inner())
                .0;
        }
        true
    }
}

#[derive(Deserialize)]
struct Range {
    a_tl_ns: Option<i64>,
    b_tl_ns: Option<i64>,
    ids: Option<Vec<String>>,
}

fn track_json(p: &ProjectV1) -> Value {
    let kind = |k: TrackKind| match k {
        TrackKind::Screen => "screen",
        TrackKind::Camera => "camera",
        TrackKind::Mic => "mic",
        TrackKind::SystemAudio => "system_audio",
        TrackKind::DeviceAudio => "device_audio",
        TrackKind::Music => "music",
    };
    let laid_over = |t: &Track| {
        let kind = if t.kind == TrackKind::Music {
            "music"
        } else {
            "voice_over"
        };
        json!({
            "id": t.id, "kind": kind, "duration_ns": t.duration_ns,
            "name": sc_core::sounds::name_of(t),
            "effect": t.extra.get(sc_core::takes::EFFECT_KEY),
            "speech": sc_core::speech::Speech::read(t),
        })
    };
    Value::Array(
        p.recording
            .tracks
            .iter()
            .map(|t| json!({ "id": t.id, "kind": kind(t.kind), "take": t.take }))
            .chain(p.sound_tracks.iter().map(laid_over))
            .collect(),
    )
}

/// The bundled families only: the phone offers no system fonts (docs/PLAN.md D.5).
pub fn editor_fonts() -> Value {
    let bundled: Vec<Value> = sc_text::fonts::BUNDLED
        .iter()
        .map(|f| {
            let lo = f.faces.iter().map(|x| x.weights.0).min().unwrap_or(400);
            let hi = f.faces.iter().map(|x| x.weights.1).max().unwrap_or(400);
            let mut weights: Vec<u32> = f
                .faces
                .iter()
                .flat_map(|x| [x.weights.0, x.weights.1])
                .collect();
            weights.sort_unstable();
            weights.dedup();
            json!({
                "name": f.name,
                "kind": f.kind,
                "default_weight": f.default_weight,
                "weights": [lo, hi],
                "static_weights": weights,
                "italic": f.faces.iter().any(|x| x.italic),
                "faces": f.faces.iter().map(|x| json!({
                    "file": x.file, "italic": x.italic, "weights": [x.weights.0, x.weights.1],
                })).collect::<Vec<_>>(),
                "variable": f.faces.iter().any(|x| x.weights.0 < x.weights.1),
            })
        })
        .collect();
    json!({ "bundled": bundled, "system": Vec::<String>::new() })
}

impl Engine {
    pub fn editor(self: &Arc<Self>, action: &str, args: &Value) -> Reply {
        match action {
            "state" => self.editor_state(),
            "edit" => self.editor_edit(
                &arg::<EditOp>(args, "op")?,
                opt::<String>(args, "coalesce")?.as_deref(),
            ),
            "zoom_to_clicks" => self.editor_zoom_to_clicks(),
            "undo" => self.editor_history(|h| h.undo()),
            "redo" => self.editor_history(|h| h.redo()),
            "seal" => self.editor_history(|h| {
                h.seal();
                false
            }),
            "copy" => self.editor_copy(&arg::<Range>(args, "range")?, false),
            "cut" => self.editor_copy(&arg::<Range>(args, "range")?, true),
            "paste" => self.editor_paste(arg(args, "at_tl_ns")?),
            "play" => self.editor_play(opt(args, "from_tl_ns")?),
            "pause" => self.editor_pause(),
            "silences" => self.editor_silences(
                opt(args, "threshold_db")?,
                opt(args, "min_ms")?.unwrap_or(sc_core::silence::DEFAULT_MIN_MS),
                opt(args, "pad_ms")?.unwrap_or(sc_core::silence::DEFAULT_PAD_MS),
            ),
            "rename" => {
                let dir = self
                    .editor_dir()
                    .ok_or("no project is open in the editor")?;
                let title = arg::<String>(args, "title")?;
                self.rename_recording(&dir, &title).map(|d| json!(d))
            }
            "background_image" => self.editor_background_image(&arg::<String>(args, "path")?),
            "fonts" => Ok(editor_fonts()),
            "sensitive_find" => self.sensitive_find(),
            "sensitive_stop" => self.sensitive_stop(),
            "versions" => {
                self.editor_save_now();
                let dir = self
                    .editor_dir()
                    .ok_or("no project is open in the editor")?;
                Ok(json!(sc_core::versions::list(&dir)))
            }
            "restore_version" => self.editor_restore(&arg::<String>(args, "name")?),
            "captions_status" | "captions_audio" | "captions_apply" | "captions_remove" => {
                self.editor_captions(action, args)
            }
            "add_take" => self.editor_add_take(&arg::<crate::assemble::TakeSpec>(args, "take")?),
            "add_voice" => {
                self.editor_add_voice(&arg::<crate::assemble::VoiceSpec>(args, "voice")?)
            }
            "stickers" => Ok(sc_text::stickers::list()),
            "effects" => {
                let mut lists = sc_core::effects::offered();
                lists["caption_looks"] = sc_core::captions::looks();
                Ok(lists)
            }
            "sticker_picture" | "effect_sound" | "looks_strip" | "whole_screen" | "cover" => {
                self.editor_effect_file(action, args)
            }
            a if a.starts_with("add_") => self.editor_add(action, args),
            a if a.starts_with("speech_") => self.editor_speech(a, args),
            "sound_fix" => {
                self.editor_sound_fix(arg(args, "even_loudness")?, arg(args, "less_noise")?)
            }
            "set_muted" => {
                // While a camera take records, the timeline plays silently unless asked (the
                // microphone would pick it up; desktop ADR-080). Reset to false afterwards.
                let muted = arg::<bool>(args, "muted")?;
                if let Some(p) = lock(&self.editor.playback).as_ref() {
                    p.set_muted(muted);
                }
                Ok(json!({ "muted": muted }))
            }
            a if a.starts_with("export_") => self.export_action(a, args),
            other => Err(format!("unknown editor action {other:?}")),
        }
    }

    pub(crate) fn with_session<T>(
        &self,
        f: impl FnOnce(&mut Session) -> Result<T, String>,
    ) -> Result<T, String> {
        let mut s = lock(&self.editor.session);
        let s = s.as_mut().ok_or("no project is open in the editor")?;
        f(s)
    }

    pub(crate) fn editor_id(&self) -> Option<u64> {
        lock(&self.editor.session).as_ref().map(|s| s.id)
    }

    /// Returns the new session's id.
    pub fn editor_open(self: &Arc<Self>, dir: &Path) -> Result<u64, String> {
        let project = ProjectV1::load(dir).map_err(|e| format!("open {}: {e}", dir.display()))?;
        if project.state == ProjectState::Recording {
            return Err("this recording is still in progress".into());
        }
        missing_files_error(&project, dir)?;
        crate::editor_add::sweep(dir);
        self.editor_save_now();
        let doc = sc_player::timeline_doc(&project);
        let limits = Limits::for_project(&project, &doc);
        let fps = project.recording.screen.fps_requested.clamp(1, 120);
        let project = Arc::new(project);
        let playback = sc_player::output::Playback::start(
            project.clone(),
            dir,
            self.decoder.clone(),
            doc.clone(),
        );
        let id = self.editor.next_id.fetch_add(1, Ordering::SeqCst) + 1;
        let mut g = lock(&self.editor.session);
        let old_playback = lock(&self.editor.playback).replace(playback);
        let before = g.take();
        let retitled = before
            .as_ref()
            .is_some_and(|old| old.dir == dir && old.retitled);
        *g = Some(Session {
            id,
            dir: dir.to_path_buf(),
            project: project.clone(),
            history: History::new(doc),
            limits,
            clipboard: Clipboard::default(),
            playhead: 0,
            playing: false,
            saved_rev: 0,
            changed_at: None,
            fps,
            opened_at: Instant::now(),
            first_frame_ms: None,
            retitled,
            unsaved: false,
            loudness: None,
            gone: Gone::default(),
        });
        drop(g);
        if let Some(p) = old_playback {
            p.pause();
        }
        if let Some(old) = before.filter(|old| old.dir != dir) {
            save_closed(&old);
            self.settle_folder(old);
        }
        self.editor.kick();
        self.emit("editor-open", json!({ "project_dir": dir }));
        crate::editor_media::spawn(self, id, dir.to_path_buf(), project);
        Ok(id)
    }

    pub fn editor_state(&self) -> Reply {
        let (dir, project) = self.with_session(|s| Ok((s.dir.clone(), s.project.clone())))?;
        let has_clicks = sc_core::pointer::has_log(&project, &dir);
        let knows_clicks = sc_core::pointer::knows_clicks(&dir);
        self.with_session(|s| {
            Ok(json!({
                "project_dir": s.dir,
                "title": s.project.title,
                "rec_len_ns": s.limits.rec_len_ns,
                "fps": s.fps,
                "tracks": track_json(&s.project),
                "segments": s.project.recording.screen.segments.iter().map(|g| json!({
                    "id": g.id, "start_rec_ns": g.start_rec_ns, "end_rec_ns": g.end_rec_ns,
                })).collect::<Vec<_>>(),
                "doc": s.history.doc(),
                "markers": timeline_markers(s.history.doc()),
                "chapters": chapters(s.history.doc()),
                "finds_text": crate::sensitive::reader().is_some(),
                "has_clicks": has_clicks,
                "knows_clicks": knows_clicks,
                "finds_people": self.decoder.people().is_some(),
                "joined": s.project.recording.joined.iter().map(|p| json!({
                    "start_rec_ns": p.start_rec_ns, "title": p.title,
                })).collect::<Vec<_>>(),
                "newer": sc_core::uses::newer_notice(&s.project),
                "revision": s.history.revision(),
                "can_undo": s.history.can_undo(),
                "can_redo": s.history.can_redo(),
                "playhead_tl_ns": s.playhead,
                "playing": s.playing,
                "clipboard_ns": s.clipboard.len(),
                "frames_presented": self.editor.frames.load(Ordering::Relaxed),
                "first_frame_ms": s.first_frame_ms,
            }))
        })
    }

    pub(crate) fn doc_changed(&self, s: &mut Session) -> Value {
        s.changed_at = Some(Instant::now());
        let dur = s.duration();
        if s.playhead > dur {
            s.playhead = dur;
        }
        if let Some(p) = lock(&self.editor.playback).as_ref() {
            p.set_doc(s.history.doc().clone());
        }
        let v = json!({
            "doc": s.history.doc(),
            "markers": timeline_markers(s.history.doc()),
            "chapters": chapters(s.history.doc()),
            "revision": s.history.revision(),
            "can_undo": s.history.can_undo(),
            "can_redo": s.history.can_redo(),
            "playhead_tl_ns": s.playhead,
        });
        self.emit("editor-doc", v.clone());
        self.editor.poke();
        v
    }

    /// Same as the Mac's `editor_zoom_to_clicks`; only recordings copied from a computer have clicks.
    fn editor_zoom_to_clicks(&self) -> Reply {
        let (items, had) = self.with_session(|s| {
            Ok((
                sc_core::zoom::from_clicks(&s.project, &s.dir),
                s.history.doc().zooms.iter().any(|z| z.auto),
            ))
        })?;
        if items.is_empty() && !had {
            return Err("No clicks were recorded to zoom to.".into());
        }
        self.editor_edit(&EditOp::SetAutoZooms { items }, None)
    }

    fn editor_edit(&self, op: &EditOp, coalesce: Option<&str>) -> Reply {
        self.with_session(|s| {
            sc_core::pictures::check_file(op, &s.dir).map_err(|e| e.to_string())?;
            let changed = s
                .history
                .apply(op, &s.limits, coalesce)
                .map_err(|e| e.to_string())?;
            Ok(if changed {
                self.doc_changed(s)
            } else {
                json!({ "revision": s.history.revision() })
            })
        })
    }

    fn editor_history(&self, f: impl FnOnce(&mut History) -> bool) -> Reply {
        self.with_session(|s| {
            Ok(if f(&mut s.history) {
                self.doc_changed(s)
            } else {
                json!({ "revision": s.history.revision() })
            })
        })
    }

    fn editor_restore(&self, name: &str) -> Reply {
        self.editor_save_now();
        self.with_session(|s| {
            let doc = sc_core::versions::doc(&s.dir, &s.project, name)?;
            sc_core::versions::keep_saved(&s.dir)?;
            Ok(if s.history.commit(doc, None) {
                self.doc_changed(s)
            } else {
                json!({ "revision": s.history.revision() })
            })
        })
    }

    fn editor_copy(&self, r: &Range, cut: bool) -> Reply {
        self.with_session(|s| {
            let doc = s.history.doc().clone();
            let (cb, del) = match (&r.ids, r.a_tl_ns, r.b_tl_ns) {
                (Some(ids), _, _) if !ids.is_empty() => (
                    copy_clips(&doc, ids).map_err(|e| e.to_string())?,
                    EditOp::DeleteClips { ids: ids.clone() },
                ),
                (_, Some(a), Some(b)) if b != a => (
                    copy_range(&doc, a.min(b), a.max(b)),
                    EditOp::DeleteRange {
                        a_tl_ns: a.min(b),
                        b_tl_ns: a.max(b),
                    },
                ),
                _ => return Err("nothing is selected".into()),
            };
            let len = cb.len();
            s.clipboard = cb;
            if cut {
                s.history.seal();
                s.history
                    .apply(&del, &s.limits, None)
                    .map_err(|e| e.to_string())?;
                let mut v = self.doc_changed(s);
                v["clipboard_ns"] = json!(len);
                return Ok(v);
            }
            Ok(json!({ "clipboard_ns": len }))
        })
    }

    fn editor_paste(&self, at: i64) -> Reply {
        self.with_session(|s| {
            if s.clipboard.is_empty() {
                return Err("the clipboard is empty".into());
            }
            let op = EditOp::Paste {
                at_tl_ns: at,
                clipboard: s.clipboard.clone(),
            };
            s.history.seal();
            s.history
                .apply(&op, &s.limits, None)
                .map_err(|e| e.to_string())?;
            Ok(self.doc_changed(s))
        })
    }

    fn editor_play(&self, from: Option<i64>) -> Reply {
        let start = self.with_session(|s| {
            let dur = s.duration();
            let mut at = from.unwrap_or(s.playhead).clamp(0, dur);
            if at >= dur - 1_000_000 {
                at = 0;
            }
            s.playhead = at;
            s.playing = true;
            Ok(at)
        })?;
        if let Some(p) = lock(&self.editor.playback).as_ref() {
            p.play(start);
        }
        self.editor.poke();
        self.emit_playhead(start, true);
        Ok(json!({ "playhead_tl_ns": start, "playing": true }))
    }

    pub fn editor_pause(&self) -> Reply {
        let now = lock(&self.editor.playback)
            .as_ref()
            .filter(|p| p.playing())
            .map(|p| p.now_tl());
        if let Some(p) = lock(&self.editor.playback).as_ref() {
            p.pause();
        }
        let at = self.with_session(|s| {
            if s.playing
                && let Some(t) = now
            {
                s.playhead = t.clamp(0, s.duration());
            }
            s.playing = false;
            Ok(s.playhead)
        })?;
        self.editor.poke();
        self.emit_playhead(at, false);
        Ok(json!({ "playhead_tl_ns": at, "playing": false }))
    }

    pub fn editor_seek(&self, tl: i64) -> Reply {
        let playing = self.with_session(|s| {
            s.playhead = tl.clamp(0, s.duration());
            Ok(s.playing)
        })?;
        if playing && let Some(p) = lock(&self.editor.playback).as_ref() {
            p.play(tl);
        }
        self.editor.poke();
        Ok(Value::Null)
    }

    pub fn emit_playhead(&self, tl: i64, playing: bool) {
        self.emit(
            "editor-playhead",
            json!({ "tl_ns": tl, "playing": playing }),
        );
    }

    pub fn editor_save_now(&self) {
        self.editor_save(false);
    }

    /// Writes outside the session lock, which playback takes every frame; saves run one at a
    /// time so an older revision never lands after a newer one.
    fn editor_save(&self, force: bool) {
        let _one_at_a_time = lock(&SAVING);
        let (dir, rev, base, p) = {
            let guard = lock(&self.editor.session);
            let Some(s) = guard.as_ref() else { return };
            let rev = s.history.revision();
            if !force && rev == s.saved_rev && !s.unsaved {
                return;
            }
            let mut p = (*s.project).clone();
            s.history.doc().apply_to(&mut p);
            (s.dir.clone(), rev, s.project.clone(), p)
        };
        if let Err(e) = p.save(&dir) {
            tracing::warn!(dir = %dir.display(), "autosave: {e}");
            return;
        }
        let mut guard = lock(&self.editor.session);
        if let Some(s) = guard.as_mut().filter(|s| s.dir == dir) {
            s.saved_rev = rev;
            // A take or title that arrived during the write is in `s.project`, not in `p`.
            s.unsaved = !Arc::ptr_eq(&s.project, &base);
            if s.unsaved {
                s.changed_at = Some(Instant::now());
                return;
            }
            s.project = Arc::new(p);
            if s.history.revision() == rev {
                s.changed_at = None;
            }
        }
    }

    /// `Engine::based_on` for the project open in the editor, whose session would otherwise write
    /// the earlier `rev` back. False when `dir` is not open.
    pub(crate) fn editor_based_on(
        &self,
        dir: &Path,
        project_id: &str,
        rev: &str,
        edited_at: Option<i64>,
    ) -> bool {
        {
            let mut guard = lock(&self.editor.session);
            let Some(s) = guard.as_mut().filter(|s| s.dir == dir) else {
                return false;
            };
            sc_core::landing::based_on(Arc::make_mut(&mut s.project), project_id, rev, edited_at);
        }
        self.editor_save(true);
        true
    }

    pub fn editor_autosave_tick(&self) {
        let due = lock(&self.editor.session)
            .as_ref()
            .and_then(|s| s.changed_at)
            .is_some_and(|t| t.elapsed() >= AUTOSAVE_AFTER);
        if due {
            self.editor_save_now();
        }
    }

    fn editor_background_image(&self, path: &str) -> Reply {
        let dir = self.with_session(|s| Ok(s.dir.clone()))?;
        let src = Path::new(path);
        let meta = std::fs::metadata(src).map_err(|e| format!("{}: {e}", src.display()))?;
        if !meta.is_file() {
            return Err(format!("{} is not an image file.", src.display()));
        }
        if meta.len() > MAX_BACKGROUND_BYTES {
            return Err(format!(
                "{} is too large for a background (the limit is {} MB).",
                src.display(),
                MAX_BACKGROUND_BYTES / (1024 * 1024)
            ));
        }
        let bg = sc_core::project::copy_background_asset(src, &dir).map_err(|e| e.to_string())?;
        serde_json::to_value(bg).map_err(|e| e.to_string())
    }

    /// A camera take recorded while the timeline played from `at_tl_ns` (desktop ADR-080, iOS
    /// ADR-065).
    fn editor_add_take(self: &Arc<Self>, spec: &crate::assemble::TakeSpec) -> Reply {
        let (take, warnings) =
            crate::assemble::new_take(spec, &*self.decoder).map_err(|e| e.to_string())?;
        let at = spec.at_tl_ns;
        self.join_recorded(at, |s| {
            let len = s.limits.rec_len_ns;
            join_take(&s.project, s.history.doc(), len, &s.dir, &take, at)
        })?;
        let mut v = self.editor_state()?;
        v["warnings"] = json!(warnings);
        Ok(v)
    }

    /// A voice-over recorded while the timeline played from `at_tl_ns` (desktop ADR-106).
    fn editor_add_voice(self: &Arc<Self>, spec: &crate::assemble::VoiceSpec) -> Reply {
        let (voice, from) =
            crate::assemble::new_voice(spec, &*self.decoder).map_err(|e| e.to_string())?;
        let at = spec.at_tl_ns;
        self.join_recorded(at, |s| {
            let len = s.limits.rec_len_ns;
            join_voice(
                &s.project,
                s.history.doc(),
                len,
                &s.dir,
                &voice,
                &from,
                at,
                0,
            )
        })?;
        self.editor_state()
    }

    fn join_recorded(
        self: &Arc<Self>,
        at_tl_ns: i64,
        join: impl FnOnce(&Session) -> sc_core::Result<Joined>,
    ) -> Result<(), String> {
        let id = self.editor_id().ok_or("no project is open in the editor")?;
        self.join_open(id, |s| {
            join(s).map(|j| (j, at_tl_ns)).map_err(|e| e.to_string())
        })
    }

    /// Adds what `join` puts into the project on disk to session `id`, as one undo step. No
    /// autosave runs meanwhile: one that started earlier would write the project without it.
    pub(crate) fn join_open(
        self: &Arc<Self>,
        id: u64,
        join: impl FnOnce(&Session) -> Result<(Joined, i64), String>,
    ) -> Result<(), String> {
        let _ = self.editor_pause();
        let saving = lock(&SAVING);
        let (dir, project) = {
            let mut g = lock(&self.editor.session);
            let s = g
                .as_mut()
                .filter(|s| s.id == id)
                .ok_or("The project was closed first.")?;
            let (joined, at_tl_ns) = join(s)?;
            s.history.seal();
            let applied = s.history.apply(&joined.op, &joined.limits, None);
            s.history.seal();
            applied.map_err(|e| e.to_string())?;
            let project = Arc::new(joined.project);
            s.project = project.clone();
            s.limits = joined.limits;
            s.loudness = None;
            s.unsaved = true;
            if let Some(old) = lock(&self.editor.playback).take() {
                old.pause();
            }
            *lock(&self.editor.playback) = Some(sc_player::output::Playback::start(
                project.clone(),
                &s.dir,
                self.decoder.clone(),
                s.history.doc().clone(),
            ));
            (s.playhead, s.playing) = (at_tl_ns, false);
            self.doc_changed(s);
            (s.dir.clone(), project)
        };
        drop(saving);
        crate::editor_media::spawn(self, id, dir, project);
        self.editor_save_now();
        Ok(())
    }

    /// Even loudness and less noise (desktop ADR-107): each voice is listened to once, before the
    /// switch changes anything.
    fn editor_sound_fix(&self, even_loudness: bool, less_noise: bool) -> Reply {
        let (id, dir, project, doc) = self.with_session(|s| {
            let mut doc = s.history.doc().clone();
            doc.sound_fix.even_loudness = even_loudness;
            doc.sound_fix.less_noise = less_noise;
            Ok((s.id, s.dir.clone(), s.project.clone(), doc))
        })?;
        sc_player::voice::prepare(&project, &dir, &self.decoder, &doc)
            .map_err(|e| e.to_string())?;
        if self.editor_id() != Some(id) {
            return Err("The project was closed first.".into());
        }
        self.editor_edit(
            &EditOp::SetSoundFix {
                even_loudness,
                less_noise,
            },
            None,
        )
    }

    /// Closes session `id` and nothing else: a stale handle dropped while another project
    /// opens must not close the new one. The id is checked again under the session lock at
    /// the moment the session is taken.
    /// `settle`: move the folder to a changed title; skipped when it is about to be deleted.
    pub fn editor_close_if(&self, id: u64, settle: bool) {
        let (s, playback) = {
            let mut g = lock(&self.editor.session);
            if !g.as_ref().is_some_and(|s| s.id == id) {
                return;
            }
            let playback = lock(&self.editor.playback).take();
            let Some(s) = g.take() else { return };
            (s, playback)
        };
        self.close_speech();
        let mut at = s.playhead;
        if let Some(p) = playback {
            if s.playing && p.playing() {
                at = p.now_tl().clamp(0, s.duration());
            }
            p.pause();
        }
        self.editor.kick();
        self.emit_playhead(at, false);
        save_closed(&s);
        if settle {
            self.settle_folder(s);
        }
    }

    /// The pauses the current threshold finds, as timeline ranges, without changing anything.
    fn editor_silences(&self, threshold_db: Option<f32>, min_ms: i64, pad_ms: i64) -> Reply {
        let (id, dir, project, doc, cached) = self.with_session(|s| {
            Ok((
                s.id,
                s.dir.clone(),
                s.project.clone(),
                s.history.doc().clone(),
                s.loudness.clone(),
            ))
        })?;
        let tracks: Vec<String> = sc_player::audio::audio_track_ids(&project)
            .into_iter()
            .filter(|t| !doc.audio_mix.get(t).is_some_and(|m| m.muted))
            .collect();
        if tracks.is_empty() {
            return Err("This recording has no sound to find pauses in.".into());
        }
        let _one_scan = lock(&self.editor.scan);
        let cached = lock(&self.editor.session)
            .as_ref()
            .filter(|s| s.id == id)
            .and_then(|s| s.loudness.clone())
            .or(cached);
        let loud = match cached.filter(|l| l.tracks == tracks) {
            Some(l) => l,
            None => {
                let db = crate::editor_media::loudness_db(self, &dir, &project, &tracks)?;
                let l = Arc::new(Loudness { tracks, db });
                if let Some(s) = lock(&self.editor.session).as_mut().filter(|s| s.id == id) {
                    s.loudness = Some(l.clone());
                }
                l
            }
        };
        let suggested = sc_core::silence::suggested_threshold(&loud.db);
        let rule = sc_core::silence::QuietRule {
            threshold_db: threshold_db.unwrap_or(suggested).clamp(-80.0, -5.0),
            min_ns: min_ms.clamp(100, 10_000) * 1_000_000,
            pad_ns: pad_ms.clamp(0, 1_000) * 1_000_000,
        };
        let window = 1_000_000_000 / i64::from(crate::editor_media::PEAKS_PER_S);
        let spans = sc_core::silence::quiet_spans(&loud.db, window, rule);
        let ranges = sc_core::silence::on_doc(&doc, &spans);
        let removed: i64 = ranges.iter().map(|(a, b)| b - a).sum();
        Ok(json!({
            "ranges": ranges,
            "removed_ns": removed,
            "duration_ns": doc.duration(),
            "threshold_db": rule.threshold_db,
            "suggested_db": suggested,
        }))
    }

    pub fn editor_retitle(&self, title: &str) -> Result<(), String> {
        self.with_session(|s| {
            let mut p = (*s.project).clone();
            p.title = title.to_string();
            s.project = Arc::new(p);
            s.unsaved = true;
            s.retitled = true;
            Ok(())
        })?;
        self.editor_save(true);
        Ok(())
    }

    /// A project leaving the editor after a title change: its folder follows the title.
    fn settle_folder(&self, s: Session) {
        if s.retitled {
            self.move_folder_to_title(&s.dir, &s.project.title);
        }
    }

    pub fn editor_dir(&self) -> Option<PathBuf> {
        lock(&self.editor.session).as_ref().map(|s| s.dir.clone())
    }

    /// Rebuilds the audio output (docs/PLAN.md D.6: interruptions, route changes, foreground).
    pub fn editor_audio_reset(&self) {
        let Some((project, dir, doc, playing)) = lock(&self.editor.session).as_ref().map(|s| {
            (
                s.project.clone(),
                s.dir.clone(),
                s.history.doc().clone(),
                s.playing,
            )
        }) else {
            return;
        };
        let old = lock(&self.editor.playback).take();
        let at = old.as_ref().filter(|p| p.playing()).map(|p| p.now_tl());
        if let Some(p) = old {
            p.pause();
        }
        let p = sc_player::output::Playback::start(project, &dir, self.decoder.clone(), doc);
        if playing {
            let from = at.unwrap_or_else(|| {
                lock(&self.editor.session)
                    .as_ref()
                    .map_or(0, |s| s.playhead)
            });
            p.play(from);
        }
        *lock(&self.editor.playback) = Some(p);
        self.editor.poke();
    }

    pub fn editor_set_active(&self, active: bool) {
        self.set_active_flag(active);
        if active {
            lock(&self.editor.layer).parked = false;
            self.editor.kick();
            return;
        }
        let _ = self.editor_pause();
        self.editor_save_now();
        self.editor.speech.rest();
        let asked = {
            let mut l = lock(&self.editor.layer);
            l.park_req += 1;
            l.park_req
        };
        self.editor.kick();
        if !self.editor.await_layer(|l| l.park_ack >= asked || !l.alive) {
            tracing::warn!("set_active(false): the render thread did not park in time");
        }
        drop(lock(&self.editor.gpu));
    }

    pub fn render_parked(&self) -> bool {
        lock(&self.editor.layer).parked
    }

    pub fn preview_opens(&self) -> u64 {
        self.editor.preview_opens.load(Ordering::SeqCst)
    }

    pub fn editor_memory_warning(&self) {
        if let Some(s) = lock(&self.editor.session).as_mut() {
            s.loudness = None;
        }
        self.editor.speech.rest();
        self.editor.trim.store(true, Ordering::SeqCst);
        self.editor.kick();
    }

    pub fn editor_attach_layer(&self, ptr: u64, w: u32, h: u32) -> Result<(), String> {
        let ptr = usize::try_from(ptr).map_err(|_| "bad layer pointer".to_string())?;
        if ptr == 0 {
            return Err("null layer".into());
        }
        let serial = {
            let mut l = lock(&self.editor.layer);
            l.serial += 1;
            l.want = Some(LayerReq {
                ptr,
                size: SizePx {
                    w: w.max(2),
                    h: h.max(2),
                },
            });
            l.error = None;
            l.serial
        };
        self.editor.kick();
        if !self.editor.await_layer(|l| l.applied >= serial || !l.alive) {
            let mut l = lock(&self.editor.layer);
            if l.taking < serial {
                if l.serial == serial {
                    l.want = None;
                    l.serial += 1;
                }
                drop(l);
                self.editor.kick();
                return Err("the renderer did not take the layer in time".into());
            }
            drop(l);
            while !self.editor.await_layer(|l| l.applied >= serial || !l.alive) {}
        }
        let l = lock(&self.editor.layer);
        if !l.alive {
            return Err("the renderer is not running".into());
        }
        match &l.error {
            Some(e) if l.applied == serial => Err(e.clone()),
            _ => Ok(()),
        }
    }

    pub fn editor_resize(&self, w: u32, h: u32) {
        if let Some(want) = lock(&self.editor.layer).want.as_mut() {
            want.size = SizePx {
                w: w.max(2),
                h: h.max(2),
            };
        }
        self.editor.kick();
    }

    pub fn editor_detach_layer(&self) {
        let serial = {
            let mut l = lock(&self.editor.layer);
            if l.want.is_none() && l.applied == l.serial {
                return;
            }
            l.serial += 1;
            l.want = None;
            l.serial
        };
        self.editor.kick();
        if !self.editor.await_layer(|l| l.applied >= serial || !l.alive) {
            tracing::warn!("detach_layer: the render thread did not drop the surface in time");
        }
    }
}

/// A handle on the engine's open project (docs/PLAN.md G.2). Calls fail once another project
/// is opened or the editor is closed.
#[derive(uniffi::Object)]
pub struct EditorSession {
    engine: Arc<Engine>,
    id: u64,
}

impl std::fmt::Debug for EditorSession {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("EditorSession")
            .field("id", &self.id)
            .finish()
    }
}

impl EditorSession {
    pub fn new(engine: Arc<Engine>, id: u64) -> EditorSession {
        EditorSession { engine, id }
    }

    pub fn engine(&self) -> &Arc<Engine> {
        &self.engine
    }

    fn current(&self) -> Result<(), String> {
        if self.engine.editor_id() == Some(self.id) {
            Ok(())
        } else {
            Err("this editor was closed".into())
        }
    }

    /// `call` with a parsed reply, for Rust callers and tests.
    pub fn call_value(&self, action: &str, args: &Value) -> Reply {
        self.current()?;
        self.engine.editor(action, args)
    }
}

type Asked = (PathBuf, ExportSettings, Option<(i64, i64)>);

impl EditorSession {
    /// Saves the project and remembers the settings for the next export.
    fn export_of(&self, settings_json: &str, range_json: &str) -> ScResult<Asked> {
        self.current().map_err(ScError::from)?;
        let settings: ExportSettings = serde_json::from_str(settings_json)?;
        let range = serde_json::from_str(range_json)?;
        let settings = settings.normalized();
        crate::exports::phone_format_ok(&settings).map_err(ScError::from)?;
        let _ = self.engine.editor_pause();
        self.engine.editor_save_now();
        self.engine
            .remember_export_settings(&settings)
            .map_err(ScError::from)?;
        let dir = self
            .engine
            .editor_dir()
            .ok_or_else(|| ScError::msg("no project is open in the editor"))?;
        Ok((dir, settings, range))
    }
}

impl Drop for EditorSession {
    fn drop(&mut self) {
        self.engine.editor_close_if(self.id, true);
    }
}

#[uniffi::export]
impl EditorSession {
    pub fn call(&self, action: String, args_json: String) -> ScResult<String> {
        let args = crate::engine::parse_args(&args_json)?;
        let v = self.call_value(&action, &args).map_err(ScError::from)?;
        Ok(v.to_string())
    }

    pub fn seek(&self, tl_ns: i64) {
        if self.current().is_ok() {
            let _ = self.engine.editor_seek(tl_ns);
        }
    }

    pub fn attach_layer(&self, layer: u64, width_px: u32, height_px: u32) -> ScResult<()> {
        self.current().map_err(ScError::from)?;
        self.engine
            .editor_attach_layer(layer, width_px, height_px)
            .map_err(ScError::from)
    }

    pub fn resize(&self, width_px: u32, height_px: u32) {
        self.engine.editor_resize(width_px, height_px);
    }

    /// Returns after the render thread has dropped the surface.
    pub fn detach_layer(&self) {
        self.engine.editor_detach_layer();
    }

    pub fn audio_reset(&self) {
        if self.current().is_ok() {
            self.engine.editor_audio_reset();
        }
    }

    /// `settings_json` is an `ExportSettings` and `range_json` `[from, to]` on the timeline or
    /// `null` for all of it; the project is saved first.
    pub fn start_export(
        &self,
        settings_json: String,
        range_json: String,
        out_path: String,
    ) -> ScResult<Arc<ExportRun>> {
        let (dir, settings, range) = self.export_of(&settings_json, &range_json)?;
        let run = ExportRun::start(ExportStart {
            project_dir: dir.clone(),
            settings,
            range,
            out_path: PathBuf::from(out_path),
            export_id: dir.to_string_lossy().into_owned(),
            decoder: self.engine.decoder.clone(),
            events: Arc::new(crate::engine::ExportEvents {
                engine: Arc::downgrade(&self.engine),
                inner: self.engine.events.clone(),
            }),
        })?;
        let held: Arc<dyn std::any::Any + Send + Sync> = run.clone();
        self.engine.export_started(&dir, Arc::downgrade(&held));
        Ok(run)
    }

    /// The same as files of their own, in a new folder inside `out_dir` (desktop ADR-125).
    pub fn start_separate_export(
        &self,
        settings_json: String,
        range_json: String,
        out_dir: String,
    ) -> ScResult<Arc<SeparateExport>> {
        let (dir, mut settings, range) = self.export_of(&settings_json, &range_json)?;
        settings.out_dir = Some(PathBuf::from(out_dir));
        SeparateExport::start(&self.engine, dir, settings, range)
    }

    pub fn close(&self) -> ScResult<()> {
        self.engine.editor_close_if(self.id, true);
        Ok(())
    }
}

/// The markers where they show on `doc`'s timeline: `[{id, tl_ns, label?}]`.
fn timeline_markers(doc: &Doc) -> Value {
    json!(markers_on_timeline(&doc.edl, &doc.markers))
}

fn chapters(doc: &Doc) -> Value {
    let shown = markers_on_timeline(&doc.edl, &doc.markers);
    json!(sc_core::markers::chapters(&shown, doc.duration()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_project_with_missing_track_files_does_not_open() {
        let dir =
            std::env::temp_dir().join(format!("sc-editor-missing-{}", sc_core::ids::new_id()));
        std::fs::create_dir_all(dir.join("tracks")).expect("dir");
        let mut p = ProjectV1::new_recording(
            "id".into(),
            "T".into(),
            "2026-12-02T10:00:00+00:00".into(),
            "0.1.0".into(),
            sc_core::time::ClockKind::MachHost,
        );
        for (id, kind) in [("screen-000", TrackKind::Screen), ("mic", TrackKind::Mic)] {
            p.recording.tracks.push(
                serde_json::from_value(json!({
                    "id": id, "kind": kind, "file": format!("tracks/{id}.mov"),
                    "container": "mov_fragmented", "codec": "hevc", "first_sample_offset_ns": 0,
                    "duration_ns": null, "fragment_interval_s": 1.0,
                    "health": { "frames": 0, "dropped": 0, "writer_not_ready": 0, "gaps": [] }
                }))
                .expect("track"),
            );
        }
        std::fs::write(dir.join("tracks/screen-000.mov"), b"x").expect("screen");
        let err = missing_files_error(&p, &dir).expect_err("mic is missing");
        assert_eq!(err, "This recording is missing files: tracks/mic.mov");
        std::fs::write(dir.join("tracks/mic.mov"), b"x").expect("mic");
        assert!(missing_files_error(&p, &dir).is_ok());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
