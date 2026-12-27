//! The object Swift holds for the app's lifetime (docs/PLAN.md G.2): the desktop `Core`
//! reduced to the projects folder, the one editor session, the render thread and the events.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, Weak};
use std::time::Duration;

use sc_core::edited::Copies;
use sc_core::folder::ProjectLock;
use sc_core::project::{CameraKey, ProjectState, ProjectV1};
use sc_platform::Decoder;
use sc_record::recovery::RecoveryReport;
use serde::de::DeserializeOwned;
use serde_json::{Value, json};

use crate::editor::EditorHost;
use crate::error::{ScError, ScResult};
use crate::events::EngineEvents;

pub type Reply = Result<Value, String>;

pub(crate) fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|p| p.into_inner())
}

fn snake_to_camel(s: &str) -> String {
    let mut out = String::new();
    let mut up = false;
    for c in s.chars() {
        if c == '_' {
            up = true;
        } else if up {
            out.extend(c.to_uppercase());
            up = false;
        } else {
            out.push(c);
        }
    }
    out
}

fn arg_value<'a>(args: &'a Value, name: &str) -> Option<&'a Value> {
    args.get(name)
        .or_else(|| args.get(snake_to_camel(name)))
        .filter(|v| !v.is_null())
}

pub(crate) fn arg<T: DeserializeOwned>(args: &Value, name: &str) -> Result<T, String> {
    let v = arg_value(args, name).ok_or_else(|| format!("missing argument {name:?}"))?;
    serde_json::from_value(v.clone()).map_err(|e| format!("argument {name:?}: {e}"))
}

pub(crate) fn opt_arg<T: DeserializeOwned>(args: &Value, name: &str) -> Result<Option<T>, String> {
    arg_value(args, name)
        .map(|v| serde_json::from_value(v.clone()).map_err(|e| format!("argument {name:?}: {e}")))
        .transpose()
}

/// An empty string means no arguments.
pub(crate) fn parse_args(args_json: &str) -> ScResult<Value> {
    if args_json.trim().is_empty() {
        return Ok(json!({}));
    }
    Ok(serde_json::from_str(args_json)?)
}

/// Numbers the compose stills' files.
static STILLS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

pub fn default_camera_key() -> CameraKey {
    CameraKey::default_placement()
}

/// Absolute folders Swift gives the engine at launch (docs/PLAN.md G.2).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EngineConfig {
    pub projects_dir: String,
    pub data_dir: String,
    pub fonts_dir: String,
    pub voice_dir: String,
    pub tmp_dir: String,
    pub app_version: String,
}

/// `.sctrk` tracks go to the synthetic decoder, everything else to AVFoundation.
pub struct ProjectDecoder {
    native: Option<Arc<dyn Decoder>>,
}

impl Default for ProjectDecoder {
    fn default() -> Self {
        ProjectDecoder::new()
    }
}

impl ProjectDecoder {
    pub fn new() -> ProjectDecoder {
        #[cfg(any(target_os = "macos", target_os = "ios"))]
        let native = Some(sc_av_apple::decoder());
        #[cfg(not(any(target_os = "macos", target_os = "ios")))]
        let native = None;
        ProjectDecoder { native }
    }

    fn pick(&self, path: &Path) -> sc_platform::Result<&dyn Decoder> {
        if path.extension().is_some_and(|e| e == "sctrk") {
            return Ok(&sc_platform::synthetic::SctrkDecoder);
        }
        self.native.as_deref().ok_or_else(|| {
            sc_platform::Error::Other(format!(
                "no decoder for {} on this platform",
                path.display()
            ))
        })
    }
}

impl Decoder for ProjectDecoder {
    fn open_video(&self, path: &Path) -> sc_platform::Result<Box<dyn sc_platform::VideoReader>> {
        self.pick(path)?.open_video(path)
    }
    fn open_audio(
        &self,
        path: &Path,
        rate: u32,
        channels: u16,
    ) -> sc_platform::Result<Box<dyn sc_platform::AudioReader>> {
        self.pick(path)?.open_audio(path, rate, channels)
    }
    fn probe(&self, path: &Path) -> sc_platform::Result<sc_platform::TrackProbe> {
        self.pick(path)?.probe(path)
    }
    fn open_video_at(
        &self,
        path: &Path,
        from_file_ns: i64,
    ) -> sc_platform::Result<Box<dyn sc_platform::VideoReader>> {
        self.pick(path)?.open_video_at(path, from_file_ns)
    }
    fn open_audio_at(
        &self,
        path: &Path,
        rate: u32,
        channels: u16,
        from_file_ns: i64,
    ) -> sc_platform::Result<Box<dyn sc_platform::AudioReader>> {
        self.pick(path)?
            .open_audio_at(path, rate, channels, from_file_ns)
    }
}

#[derive(uniffi::Object)]
pub struct Engine {
    pub(crate) events: Arc<dyn EngineEvents>,
    pub(crate) projects_dir: PathBuf,
    pub(crate) data_dir: PathBuf,
    pub(crate) tmp_dir: PathBuf,
    pub(crate) app_version: String,
    pub(crate) decoder: Arc<dyn Decoder>,
    pub(crate) editor: EditorHost,
    active: AtomicBool,
    recovery: Mutex<Vec<RecoveryReport>>,
    /// Title changes that wait for the export reading the folder to end.
    folder_moves: Mutex<Vec<(PathBuf, String)>>,
    exporting: Mutex<Option<(PathBuf, crate::export_separate::Held)>>,
    pub(crate) cloud: crate::cloud::Slot,
}

impl std::fmt::Debug for Engine {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Engine")
            .field("projects_dir", &self.projects_dir)
            .finish_non_exhaustive()
    }
}

impl Engine {
    /// `Engine::new` with a chosen decoder, so host tests can read synthetic tracks only.
    pub fn start(
        cfg: EngineConfig,
        events: Arc<dyn EngineEvents>,
        decoder: Arc<dyn Decoder>,
    ) -> ScResult<Arc<Engine>> {
        let projects_dir = PathBuf::from(&cfg.projects_dir);
        let data_dir = PathBuf::from(&cfg.data_dir);
        let tmp_dir = PathBuf::from(&cfg.tmp_dir);
        for d in [&projects_dir, &data_dir, &tmp_dir] {
            if d.as_os_str().is_empty() {
                return Err(ScError::msg("EngineConfig has an empty folder"));
            }
            std::fs::create_dir_all(d)
                .map_err(|e| ScError::msg(format!("create {}: {e}", d.display())))?;
        }
        log_to(&events);
        if !cfg.fonts_dir.is_empty() {
            sc_text::fonts::set_resource_fonts_dir(PathBuf::from(&cfg.fonts_dir));
        }
        if !cfg.voice_dir.is_empty() {
            sc_voice::set_resource_dir(PathBuf::from(&cfg.voice_dir));
        }
        let removed = remove_stale_locks(&projects_dir);
        if removed > 0 {
            tracing::info!(removed, "stale project locks removed at launch");
        }
        let purged =
            crate::recently_deleted::purge_old(&projects_dir, std::time::SystemTime::now());
        if purged > 0 {
            tracing::info!(purged, "projects deleted more than 30 days ago removed");
        }
        let recovery = match sc_record::recovery::scan(&projects_dir, &*decoder) {
            Ok(r) => {
                for rep in &r {
                    tracing::info!(dir = %rep.dir.display(), outcome = ?rep.outcome, "recovery");
                }
                r
            }
            Err(e) => {
                tracing::warn!("recovery scan: {e}");
                Vec::new()
            }
        };
        let engine = Arc::new(Engine {
            events,
            projects_dir,
            data_dir,
            tmp_dir,
            app_version: cfg.app_version,
            decoder,
            editor: EditorHost::default(),
            active: AtomicBool::new(true),
            recovery: Mutex::new(recovery),
            folder_moves: Mutex::new(Vec::new()),
            exporting: Mutex::new(None),
            cloud: crate::cloud::Slot::default(),
        });
        crate::editor_render::spawn(&engine);
        Ok(engine)
    }

    pub fn emit(&self, event: &str, payload: Value) {
        self.events.on_event(event.to_string(), payload.to_string());
    }

    pub fn projects_dir(&self) -> PathBuf {
        self.projects_dir.clone()
    }

    pub fn tmp_dir(&self) -> &Path {
        &self.tmp_dir
    }

    /// False between `set_active(false)` and `set_active(true)`: no GPU work may start.
    pub fn is_active(&self) -> bool {
        self.active.load(Ordering::SeqCst)
    }

    pub(crate) fn set_active_flag(&self, active: bool) {
        self.active.store(active, Ordering::SeqCst);
    }

    pub fn recovery_report(&self) -> Reply {
        Ok(Value::Array(
            lock(&self.recovery)
                .iter()
                .map(sc_record::recovery::report_json)
                .collect(),
        ))
    }

    pub fn app_action(&self, action: &str, args: &Value) -> Reply {
        match action {
            "library" => {
                let root = self.projects_dir();
                let (items, one_id_twice) = crate::library::scan(&root);
                if one_id_twice {
                    sc_core::landing::separate_ids(&root, |d| self.in_use(d));
                }
                Ok(json!({
                    "root": root,
                    "free_bytes": Value::Null,
                    "items": items,
                }))
            }
            "library_item" => {
                let dir = self.library_dir(args)?;
                serde_json::to_value(crate::library::summarize(&dir)).map_err(|e| e.to_string())
            }
            "library_rename" => {
                let dir = self.library_dir(args)?;
                let title = args
                    .get("title")
                    .and_then(Value::as_str)
                    .ok_or("missing argument \"title\"")?;
                let to = self.rename_recording(&dir, title)?;
                Ok(json!({ "dir": to }))
            }
            "library_duplicate" => {
                let dir = self.library_dir(args)?;
                if self.editor_dir().as_deref() == Some(dir.as_path()) {
                    self.editor_save_now();
                }
                let to = sc_core::library::duplicate(&self.projects_dir(), &dir)?;
                self.emit("library-changed", json!({}));
                Ok(json!({ "dir": to }))
            }
            "library_edits" => {
                let edits: serde_json::Map<String, Value> = Copies::of(&self.projects_dir())
                    .0
                    .iter()
                    .filter_map(|c| {
                        let name = c.dir.file_name()?.to_str()?.to_owned();
                        Some((name, json!(c.edit?)))
                    })
                    .collect();
                Ok(json!(edits))
            }
            "library_edit" => Ok(json!(sc_core::edited::read(&self.library_dir(args)?))),
            // Other devices' copies next to the ones here, `[{id, edited}]` to `[other]`; with
            // `name` next to that project alone.
            "library_compare" => {
                let copies = std::cell::LazyCell::new(|| Copies::of(&self.projects_dir()));
                let items: Vec<Value> = arg(args, "items")?;
                let other = |i: &Value| {
                    let edited = serde_json::from_value(i["edited"].clone()).ok()?;
                    if i["name"].is_string() {
                        let here = sc_core::edited::read(&self.library_dir(i).ok()?)?;
                        return Some(sc_core::edited::compare(here, edited));
                    }
                    copies.compare(i["id"].as_str()?, edited)
                };
                Ok(json!(items.iter().map(other).collect::<Vec<_>>()))
            }
            "library_nearest" => {
                let project: String = arg(args, "project_id")?;
                let folder: Option<String> = opt_arg(args, "folder")?;
                let copies = Copies::of(&self.projects_dir());
                let nearest = copies.nearest(&project, opt_arg(args, "edited")?, folder.as_deref());
                Ok(json!(nearest.map(|c| &c.dir)))
            }
            "library_land" => {
                // One landing rule with the Mac (desktop ADR-084): `imported_from`, already-here
                // detection and folder naming all come from `sc_core::landing`.
                let staged = std::path::PathBuf::from(
                    args.get("staged")
                        .and_then(Value::as_str)
                        .ok_or("missing argument \"staged\"")?,
                );
                let origin = origin(args, &staged)?;
                let landed = sc_core::landing::land(&staged, &self.projects_dir(), &origin)?;
                if landed.already {
                    let _ = std::fs::remove_dir_all(&staged);
                } else {
                    self.emit("library-changed", json!({}));
                }
                let name = landed
                    .dir
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or_default();
                Ok(json!({
                    "dir": landed.dir,
                    "name": name,
                    "already": landed.already,
                    "fresh_id": landed.fresh_id,
                }))
            }
            "library_land_back" => self.land_back(args),
            "library_based_on" => {
                let dir = self.library_dir(args)?;
                let id: String = arg(args, "project_id")?;
                let rev: String = arg(args, "rev")?;
                let edited_at = opt_arg(args, "edited_at")?;
                self.based_on(&dir, &id, &rev, edited_at)?;
                Ok(Value::Null)
            }
            "library_trash" => {
                let dir = self.library_dir(args)?;
                if self.is_exporting(&dir) {
                    return Err("This recording is being exported.".into());
                }
                if self.editor_dir().as_deref() == Some(dir.as_path())
                    && let Some(id) = self.editor_id()
                {
                    self.editor_close_if(id, false);
                }
                let _lock = ProjectLock::acquire(&dir).map_err(|e| match e {
                    sc_core::Error::Locked(_) => "This recording is still in progress.".to_string(),
                    e => e.to_string(),
                })?;
                // Recently Deleted, as the Mac moves a project to the Trash (ADR-067).
                drop(_lock);
                crate::recently_deleted::delete(
                    &self.projects_dir(),
                    &dir,
                    std::time::SystemTime::now(),
                )?;
                self.emit("library-changed", json!({}));
                Ok(Value::Null)
            }
            "library_deleted" => {
                let root = self.projects_dir();
                crate::recently_deleted::purge_old(&root, std::time::SystemTime::now());
                Ok(json!({ "items": crate::recently_deleted::list(&root) }))
            }
            "library_restore" => {
                let name = args
                    .get("name")
                    .and_then(Value::as_str)
                    .ok_or("missing argument \"name\"")?;
                let dir = crate::recently_deleted::restore(&self.projects_dir(), name)?;
                self.emit("library-changed", json!({}));
                Ok(json!({ "dir": dir }))
            }
            "library_purge" => {
                let name = args.get("name").and_then(Value::as_str);
                let n = crate::recently_deleted::purge(&self.projects_dir(), name)?;
                Ok(json!({ "deleted": n }))
            }
            "poster" => {
                let dir = self.library_dir(args)?;
                let gpu = lock(&self.editor.gpu);
                if !self.is_active() {
                    return Err("The app is in the background.".into());
                }
                let file = sc_export::poster::poster(&dir, self.decoder.clone(), gpu)?;
                Ok(json!({ "path": file }))
            }
            "compose_still" => {
                let dir = self.library_dir(args)?;
                let at = args.get("at_ns").and_then(Value::as_i64).unwrap_or(0);
                let gpu = lock(&self.editor.gpu);
                if !self.is_active() {
                    return Err("The app is in the background.".into());
                }
                let n = STILLS.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                let out = self.tmp_dir().join(format!("compose-still-{n}.png"));
                let (size, screen) =
                    crate::library::compose_still(&dir, self.decoder.clone(), &out, 1280, at, gpu)?;
                Ok(json!({ "path": out, "canvas_px": size, "screen": screen }))
            }
            "new_captions_audio" => self.new_captions_audio(args),
            "new_captions_apply" => self.new_captions_apply(args),
            a if a.starts_with("cloud_") => self.cloud_action(a, args),
            "fonts" => Ok(crate::editor::editor_fonts()),
            "recovery_report" => self.recovery_report(),
            "default_camera_key" => Ok(json!(default_camera_key())),
            "export_options" | "export_preset_save" | "export_preset_delete" => {
                self.export_action(action, args)
            }
            #[cfg(debug_assertions)]
            "debug_make_demo" => {
                let dir = demo::make(self, args)?;
                self.emit("library-changed", json!({}));
                serde_json::to_value(crate::library::summarize(&dir)).map_err(|e| e.to_string())
            }
            #[cfg(debug_assertions)]
            "debug_make_store_demo" => {
                let dir = crate::store_demo::make(self, args)?;
                self.emit("library-changed", json!({}));
                serde_json::to_value(crate::library::summarize(&dir)).map_err(|e| e.to_string())
            }
            other => Err(format!("unknown app action {other:?}")),
        }
    }

    /// Desktop ADR-096: a project another device sent back takes its original's place, and the
    /// original goes to Recently Deleted.
    fn land_back(&self, args: &Value) -> Reply {
        use sc_core::landing::{SendBackError, SentBack};
        let staged: PathBuf = arg(args, "staged")?;
        let origin = origin(args, &staged)?;
        let root = self.projects_dir();
        // Add Yourself changes a project at its end only, so nothing in the engine shows it.
        let busy: Vec<PathBuf> = opt_arg::<Vec<PathBuf>>(args, "busy")?
            .unwrap_or_default()
            .iter()
            .filter_map(|d| d.canonicalize().ok())
            .collect();
        let in_use =
            |dir: &Path| self.in_use(dir) || dir.canonicalize().is_ok_and(|d| busy.contains(&d));
        let retire = |dir: &Path| {
            crate::recently_deleted::delete(&root, dir, std::time::SystemTime::now()).map(|_| ())
        };
        let (dir, already, rev, kept) =
            match sc_core::landing::land_back(&staged, &root, &origin, in_use, retire, |f| f()) {
                Ok(SentBack::Replaced { dir, already, rev }) => (dir, already, Some(rev), None),
                Ok(SentBack::Copied { landed, why }) => {
                    (landed.dir, landed.already, None, Some(why.as_str()))
                }
                Err(SendBackError::InUse) => return Ok(json!({ "in_use": true })),
                Err(SendBackError::Failed(e)) => return Err(e),
            };
        if already {
            let _ = std::fs::remove_dir_all(&staged);
        } else {
            self.emit("library-changed", json!({}));
        }
        let name = dir.file_name().map(|n| n.to_string_lossy().into_owned());
        Ok(json!({ "in_use": false, "name": name, "already": already,
            "replaced": rev.is_some(), "rev": rev, "kept": kept }))
    }

    fn in_use(&self, dir: &Path) -> bool {
        self.editor_dir().as_deref() == Some(dir)
            || self.is_exporting(dir)
            || ProjectLock::acquire(dir).is_err()
    }

    /// The copy in `dir` replaced its original on another device, whose `rev` is now `rev`, so
    /// the copy can be sent back again.
    fn based_on(
        &self,
        dir: &Path,
        project_id: &str,
        rev: &str,
        edited_at: Option<i64>,
    ) -> Result<(), String> {
        if self.editor_based_on(dir, project_id, rev, edited_at) {
            return Ok(());
        }
        let mut p = ProjectV1::load(dir).map_err(|e| e.to_string())?;
        if sc_core::landing::based_on(&mut p, project_id, rev, edited_at) {
            p.save(dir).map_err(|e| e.to_string())?;
        }
        Ok(())
    }

    /// `args.name` is a folder name directly inside the projects folder.
    pub(crate) fn library_dir(&self, args: &Value) -> Result<PathBuf, String> {
        let name = args
            .get("name")
            .and_then(Value::as_str)
            .ok_or("missing argument \"name\"")?;
        let dir = crate::library::project_in(&self.projects_dir(), name)
            .ok_or("no such recording in the library")?;
        // A folder whose project does not load is still listed (unreadable) and can be deleted.
        let recording = ProjectV1::load(&dir).is_ok_and(|p| p.state == ProjectState::Recording);
        if recording && recording_in_progress(&dir) {
            return Err("This recording is still in progress.".into());
        }
        Ok(dir)
    }

    /// The folder follows the title, except while the editor has it open (it moves when the
    /// editor closes) or an export is reading it.
    pub fn rename_recording(&self, dir: &Path, title: &str) -> Result<PathBuf, String> {
        let title = title.trim();
        if title.is_empty() {
            return Err("A recording needs a name.".into());
        }
        if self.editor_dir().as_deref() == Some(dir) {
            self.editor_retitle(title)?;
            self.title_changed(dir, dir, title);
            return Ok(dir.to_path_buf());
        }
        let mut p = ProjectV1::load(dir).map_err(|e| e.to_string())?;
        p.title = title.to_string();
        p.save(dir).map_err(|e| e.to_string())?;
        self.title_changed(dir, dir, title);
        Ok(self.move_folder_to_title(dir, title))
    }

    pub fn move_folder_to_title(&self, dir: &Path, title: &str) -> PathBuf {
        if self.is_exporting(dir) {
            lock(&self.folder_moves).push((dir.to_path_buf(), title.to_string()));
            return dir.to_path_buf();
        }
        let mut last = None;
        for _ in 0..10 {
            match sc_core::folder::rename_project_dir(dir, title) {
                Ok(to) => {
                    if to != dir {
                        self.title_changed(dir, &to, title);
                    }
                    return to;
                }
                Err(e) => last = Some(e),
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        if let Some(e) = last {
            tracing::warn!(dir = %dir.display(), "rename folder: {e}");
        }
        dir.to_path_buf()
    }

    /// The project in `from` is titled `title` and lives in `to`.
    pub fn title_changed(&self, from: &Path, to: &Path, title: &str) {
        self.emit(
            "project-renamed",
            json!({ "from": from, "to": to, "title": title }),
        );
        self.emit("library-changed", json!({}));
    }

    pub(crate) fn is_exporting(&self, dir: &Path) -> bool {
        lock(&self.exporting)
            .as_ref()
            .is_some_and(|(d, run)| d == dir && run.strong_count() > 0)
    }

    pub(crate) fn export_started(&self, dir: &Path, run: crate::export_separate::Held) {
        *lock(&self.exporting) = Some((dir.to_path_buf(), run));
    }

    /// Desktop `on_export_state` for `done`, `canceled` and `failed`.
    pub(crate) fn on_export_end(&self) {
        lock(&self.exporting).take();
        let moves: Vec<(PathBuf, String)> = lock(&self.folder_moves).drain(..).collect();
        for (dir, title) in moves {
            if self.editor_dir().as_deref() != Some(dir.as_path()) {
                self.move_folder_to_title(&dir, &title);
            }
        }
    }
}

#[uniffi::export]
impl Engine {
    #[uniffi::constructor]
    pub fn new(cfg: EngineConfig, events: Arc<dyn EngineEvents>) -> ScResult<Arc<Engine>> {
        Engine::start(cfg, events, Arc::new(ProjectDecoder::new()))
    }

    pub fn app(&self, action: String, args_json: String) -> ScResult<String> {
        let args = parse_args(&args_json)?;
        let v = self.app_action(&action, &args).map_err(ScError::from)?;
        Ok(v.to_string())
    }

    pub fn recording_begin(&self, spec_json: String) -> ScResult<String> {
        crate::assemble::begin(&self.projects_dir, &spec_json, &self.app_version)
    }

    pub fn recording_finish(&self, dir: String, result_json: String) -> ScResult<String> {
        let r = crate::assemble::finish(Path::new(&dir), &result_json, &*self.decoder)?;
        self.emit("library-changed", json!({}));
        Ok(r)
    }

    pub fn recording_discard(&self, dir: String) -> ScResult<()> {
        crate::assemble::discard(Path::new(&dir))?;
        self.emit("library-changed", json!({}));
        Ok(())
    }

    pub fn add_tracks(&self, dir: String, spec_json: String) -> ScResult<String> {
        if self.editor_dir().as_deref() == Some(Path::new(&dir)) {
            return Err(ScError::msg("Close the editor before adding tracks."));
        }
        let r = crate::assemble::add_tracks(Path::new(&dir), &spec_json, &*self.decoder)?;
        self.emit("library-changed", json!({}));
        Ok(r)
    }

    /// Closes any other open project first.
    pub fn open_editor(
        self: Arc<Self>,
        dir: String,
    ) -> ScResult<Arc<crate::editor::EditorSession>> {
        let id = self.editor_open(Path::new(&dir)).map_err(ScError::from)?;
        Ok(Arc::new(crate::editor::EditorSession::new(self, id)))
    }

    /// `false` returns once the render thread is parked, playback is paused, autosave is
    /// flushed and no thumbnail or poster render is in flight.
    pub fn set_active(&self, active: bool) {
        self.editor_set_active(active);
    }

    pub fn memory_warning(&self) {
        self.editor_memory_warning();
    }
}

/// Who sent the project in `staged` and the `rev` it had, worked out here when `args` has none.
fn origin(args: &Value, staged: &Path) -> Result<sc_core::landing::Origin, String> {
    let rev = opt_arg::<String>(args, "rev")?.filter(|r| !r.is_empty());
    Ok(sc_core::landing::Origin {
        device_id: opt_arg(args, "device_id")?,
        rev: rev.map_or_else(|| sc_core::landing::rev(staged), Ok)?,
    })
}

fn recording_in_progress(dir: &Path) -> bool {
    matches!(ProjectLock::acquire(dir), Err(sc_core::Error::Locked(_)))
}

/// At launch no take is being written, so every project's `.lock` is stale (D.6, trap 15).
fn remove_stale_locks(projects_dir: &Path) -> usize {
    let Ok(rd) = std::fs::read_dir(projects_dir) else {
        return 0;
    };
    let mut n = 0;
    for e in rd.flatten() {
        let p = e.path();
        let is_sc = p
            .file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.ends_with(sc_core::folder::PROJECT_SUFFIX));
        if !is_sc || !p.is_dir() {
            continue;
        }
        let l = p.join(sc_core::folder::LOCK_FILE_NAME);
        if l.is_file() {
            match std::fs::remove_file(&l) {
                Ok(()) => n += 1,
                Err(e) => tracing::warn!(lock = %l.display(), "remove stale lock: {e}"),
            }
        }
    }
    n
}

/// The events an export emits, watched for the `export-state` that ends it.
pub(crate) struct ExportEvents {
    pub engine: Weak<Engine>,
    pub inner: Arc<dyn EngineEvents>,
}

impl EngineEvents for ExportEvents {
    fn on_event(&self, name: String, json: String) {
        let ended = name == "export-state"
            && serde_json::from_str::<Value>(&json).is_ok_and(|v| {
                matches!(
                    v.get("state").and_then(Value::as_str),
                    Some("done" | "canceled" | "failed")
                )
            });
        self.inner.on_event(name, json);
        if ended && let Some(e) = self.engine.upgrade() {
            e.on_export_end();
        }
    }
}

fn log_sink() -> &'static Mutex<Option<Arc<dyn EngineEvents>>> {
    static SINK: OnceLock<Mutex<Option<Arc<dyn EngineEvents>>>> = OnceLock::new();
    SINK.get_or_init(|| Mutex::new(None))
}

/// `tracing` events at info and above reach the newest engine's callback as `engine-log`.
fn log_to(events: &Arc<dyn EngineEvents>) {
    *lock(log_sink()) = Some(events.clone());
    static INSTALLED: OnceLock<bool> = OnceLock::new();
    INSTALLED.get_or_init(|| tracing::subscriber::set_global_default(LogForwarder).is_ok());
}

struct LogForwarder;

#[derive(Default)]
struct LogLine {
    message: String,
    fields: Vec<String>,
}

impl tracing::field::Visit for LogLine {
    fn record_str(&mut self, field: &tracing::field::Field, value: &str) {
        if field.name() == "message" {
            self.message = value.to_string();
        } else {
            self.fields.push(format!("{}={value}", field.name()));
        }
    }

    fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
        if field.name() == "message" {
            self.message = format!("{value:?}");
        } else {
            self.fields.push(format!("{}={value:?}", field.name()));
        }
    }
}

impl tracing::Subscriber for LogForwarder {
    fn enabled(&self, metadata: &tracing::Metadata<'_>) -> bool {
        *metadata.level() <= tracing::Level::INFO
    }

    fn max_level_hint(&self) -> Option<tracing::level_filters::LevelFilter> {
        Some(tracing::level_filters::LevelFilter::INFO)
    }

    fn new_span(&self, _span: &tracing::span::Attributes<'_>) -> tracing::span::Id {
        tracing::span::Id::from_u64(1)
    }

    fn record(&self, _span: &tracing::span::Id, _values: &tracing::span::Record<'_>) {}

    fn record_follows_from(&self, _span: &tracing::span::Id, _follows: &tracing::span::Id) {}

    fn event(&self, event: &tracing::Event<'_>) {
        let Some(sink) = lock(log_sink()).clone() else {
            return;
        };
        let mut line = LogLine::default();
        event.record(&mut line);
        let meta = event.metadata();
        let level = match *meta.level() {
            tracing::Level::ERROR => "error",
            tracing::Level::WARN => "warn",
            tracing::Level::INFO => "info",
            tracing::Level::DEBUG => "debug",
            tracing::Level::TRACE => "trace",
        };
        let mut message = line.message;
        if !line.fields.is_empty() {
            message = format!("{message} {}", line.fields.join(" "));
        }
        sink.on_event(
            "engine-log".into(),
            json!({ "level": level, "target": meta.target(), "message": message }).to_string(),
        );
    }

    fn enter(&self, _span: &tracing::span::Id) {}

    fn exit(&self, _span: &tracing::span::Id) {}
}

/// `debug_make_demo` (docs/PLAN.md M1.2).
#[cfg(debug_assertions)]
pub mod demo {
    use std::path::{Path, PathBuf};
    use std::sync::Arc;
    use std::time::{Duration, Instant};

    use sc_core::folder::{LocalDateTime, ProjectLock};
    use sc_core::project::{
        AudioInfo, AudioMixEntry, CameraOverlay, ColorInfo, EndReason, ProjectState, ProjectV1,
        Resolution, ScreenSegment, SourceDescriptor, StartReason, Track, TrackHealth, TrackKind,
        Via, VideoInfo,
    };
    use sc_core::time::{ClockKind, HostTime};
    use sc_geometry::{RectPx, SizePx};
    use sc_platform::{
        Append, AudioBuffer, AudioData, AudioWriterSpec, CpuNv12Frame, FrameBuffer, StreamTag,
        TrackWriter, VideoCodec, VideoFrame, VideoWriterSpec, WriterFactory,
    };
    use serde_json::{Value, json};

    use super::{Engine, opt_arg};

    pub const RATE: u32 = 48_000;
    pub const FPS: u32 = 30;
    const MS: i64 = 1_000_000;
    pub const CLICK_MS: i64 = 30;

    /// Optional args: `seconds` (2..=600, default 6), `camera`, `title`, `sctrk`, `newer`.
    pub fn make(engine: &Engine, args: &Value) -> Result<PathBuf, String> {
        let seconds: i64 = opt_arg::<i64>(args, "seconds")?.unwrap_or(6).clamp(2, 600);
        let camera = opt_arg::<bool>(args, "camera")?.unwrap_or(false);
        let title = opt_arg::<String>(args, "title")?.unwrap_or_else(|| "Demo".into());
        let sctrk = opt_arg::<bool>(args, "sctrk")?.unwrap_or(false);
        let newer = opt_arg::<bool>(args, "newer")?.unwrap_or(false);
        let now = LocalDateTime::now();
        let dir = sc_core::folder::create_project_dir(&engine.projects_dir, &now, &title)
            .map_err(|e| e.to_string())?;
        let made = (|| {
            let _lock = ProjectLock::acquire(&dir).map_err(|e| e.to_string())?;
            std::fs::create_dir_all(dir.join("tracks")).map_err(|e| e.to_string())?;
            let mut p = build(
                &dir,
                &now,
                &title,
                seconds,
                camera,
                sctrk,
                &engine.app_version,
            )?;
            if newer {
                let uses = json!([{ "id": "demo-newer", "name": "music" }]);
                p.extra.insert(sc_core::uses::KEY.into(), uses);
            }
            p.save(&dir).map_err(|e| e.to_string())
        })();
        if let Err(e) = made {
            let _ = std::fs::remove_dir_all(&dir);
            return Err(format!("demo project: {e}"));
        }
        Ok(dir)
    }

    pub(crate) fn health(frames: u64) -> TrackHealth {
        TrackHealth {
            frames,
            dropped: 0,
            writer_not_ready: 0,
            gaps: Vec::new(),
            extra: Default::default(),
        }
    }

    /// Tried in order; the simulator may have no HEVC encoder.
    #[derive(Clone, Copy, PartialEq, Eq, Debug)]
    pub(crate) enum Kind {
        Hevc,
        H264,
        Sctrk,
    }

    impl Kind {
        pub(crate) fn order(sctrk: bool) -> &'static [Kind] {
            if sctrk || !cfg!(any(target_os = "macos", target_os = "ios")) {
                &[Kind::Sctrk]
            } else if cfg!(target_env = "sim") {
                &[Kind::H264, Kind::Hevc, Kind::Sctrk]
            } else {
                &[Kind::Hevc, Kind::H264, Kind::Sctrk]
            }
        }

        pub(crate) fn ext(self) -> &'static str {
            if self == Kind::Sctrk { "sctrk" } else { "mov" }
        }

        pub(crate) fn container(self) -> &'static str {
            if self == Kind::Sctrk {
                "sctrk"
            } else {
                "mov_fragmented"
            }
        }

        pub(crate) fn codec(self, audio: bool) -> &'static str {
            match (self, audio) {
                (Kind::Sctrk, _) => "sctrk",
                (_, true) => "aac",
                (Kind::Hevc, false) => "hevc",
                (Kind::H264, false) => "h264",
            }
        }

        pub(crate) fn writers(self) -> Arc<dyn WriterFactory> {
            match self {
                Kind::Sctrk => Arc::new(sc_platform::synthetic::SctrkWriterFactory),
                #[cfg(any(target_os = "macos", target_os = "ios"))]
                _ => sc_av_apple::writers(),
                #[cfg(not(any(target_os = "macos", target_os = "ios")))]
                _ => Arc::new(sc_platform::synthetic::SctrkWriterFactory),
            }
        }
    }

    /// The AVFoundation inputs expect real-time data, so a fast writer sees `NotReady`.
    fn append(
        w: &mut dyn TrackWriter,
        mut f: impl FnMut(&mut dyn TrackWriter) -> sc_platform::Result<Append>,
    ) -> Result<(), String> {
        let t0 = Instant::now();
        loop {
            match f(w).map_err(|e| e.to_string())? {
                Append::Written => return Ok(()),
                Append::NotReady if t0.elapsed() < Duration::from_secs(10) => {
                    std::thread::sleep(Duration::from_millis(2));
                }
                Append::NotReady => return Err("the track writer stayed busy".into()),
            }
        }
    }

    /// The top band flashes white with each click, so sync can be judged by eye.
    pub fn main_frame(size: SizePx, i: u32) -> CpuNv12Frame {
        let mut f = CpuNv12Frame::filled(size, 40, 150, 110, false);
        let (w, h) = (size.w as usize, size.h as usize);
        let in_second = i64::from(i % FPS) * 1000 / i64::from(FPS);
        let flash = in_second < CLICK_MS.max(1000 / i64::from(FPS));
        let band = h / 8;
        let bar_x = (i % FPS) as usize * w / FPS as usize;
        let bar_w = (w / FPS as usize).max(4);
        let block = (i as usize * 8) % h.saturating_sub(40).max(1);
        for y in 0..h {
            let row = &mut f.y[y * w..(y + 1) * w];
            if y < band {
                row.fill(if flash { 235 } else { 60 });
                continue;
            }
            row[bar_x.min(w)..(bar_x + bar_w).min(w)].fill(200);
            if (block..block + 40).contains(&y) {
                row[(w / 2).min(w)..(w / 2 + 40).min(w)].fill(180);
            }
        }
        if flash {
            let uv_stride = f.uv_stride();
            for v in &mut f.uv[..(band / 2) * uv_stride] {
                *v = 128;
            }
        }
        f
    }

    fn camera_frame(size: SizePx, i: u32) -> CpuNv12Frame {
        let shade = 90 + ((i % 60) as i32 - 30).unsigned_abs() as u8 * 3;
        CpuNv12Frame::filled(size, shade, 100, 160, false)
    }

    /// Silence with a 1 kHz burst of `CLICK_MS` at the start of every second.
    pub fn click_samples(seconds: i64) -> Vec<f32> {
        let n = (seconds * i64::from(RATE)) as usize;
        let burst = (i64::from(RATE) * CLICK_MS / 1000) as usize;
        let mut v = vec![0f32; n];
        for (i, s) in v.iter_mut().enumerate() {
            let in_second = i % RATE as usize;
            if in_second < burst {
                let t = in_second as f32 / RATE as f32;
                *s = 0.8 * (2.0 * std::f32::consts::PI * 1000.0 * t).sin();
            }
        }
        v
    }

    fn write_video(
        dir: &Path,
        id: &str,
        kind: Kind,
        size: SizePx,
        seconds: i64,
        paint: fn(SizePx, u32) -> CpuNv12Frame,
    ) -> Result<(String, u64), String> {
        write_frames(dir, id, kind, size, seconds, FPS, &mut |i| paint(size, i))
    }

    /// `seconds` of `fps` frames from `paint(frame_index)` as `tracks/{id}`.
    pub(crate) fn write_frames(
        dir: &Path,
        id: &str,
        kind: Kind,
        size: SizePx,
        seconds: i64,
        fps: u32,
        paint: &mut dyn FnMut(u32) -> CpuNv12Frame,
    ) -> Result<(String, u64), String> {
        let file = format!("tracks/{id}.{}", kind.ext());
        let spec = VideoWriterSpec {
            size,
            fps,
            codec: if kind == Kind::H264 {
                VideoCodec::H264
            } else {
                VideoCodec::Hevc
            },
            keyframe_interval_s: 1.0,
            fragment_interval_s: 1.0,
            bits_per_pixel: 0.1,
        };
        let mut w = kind
            .writers()
            .video(&dir.join(&file), &spec)
            .map_err(|e| e.to_string())?;
        let frames = (seconds * i64::from(fps)) as u32;
        for i in 0..frames {
            let vf = VideoFrame {
                stream: StreamTag(1),
                pts: HostTime(0),
                size,
                content_rect_pt: None,
                content_scale: None,
                buffer: FrameBuffer(Arc::new(paint(i))),
            };
            let at = i64::from(i) * 1_000_000_000 / i64::from(fps);
            append(w.as_mut(), |w| w.append_video(&vf, at))?;
        }
        w.finish(Some(seconds * 1_000 * MS))
            .map_err(|e| e.to_string())?;
        Ok((file, u64::from(frames)))
    }

    fn write_audio(dir: &Path, kind: Kind, seconds: i64) -> Result<(String, u64), String> {
        write_samples(dir, kind, seconds, &click_samples(seconds))
    }

    /// 48 kHz mono `samples` as `tracks/mic`, `seconds` long.
    pub(crate) fn write_samples(
        dir: &Path,
        kind: Kind,
        seconds: i64,
        samples: &[f32],
    ) -> Result<(String, u64), String> {
        let file = format!("tracks/mic.{}", kind.ext());
        let mut w = kind
            .writers()
            .audio(
                &dir.join(&file),
                &AudioWriterSpec {
                    sample_rate: RATE,
                    channels: 1,
                    bitrate: AudioWriterSpec::aac_bitrate(RATE, 1),
                    fragment_interval_s: 1.0,
                },
            )
            .map_err(|e| e.to_string())?;
        let block = 4_800usize;
        for (k, chunk) in samples.chunks(block).enumerate() {
            let buf = AudioBuffer {
                pts: HostTime(0),
                sample_rate: RATE,
                channels: 1,
                frames: chunk.len() as u32,
                data: AudioData::F32Interleaved(chunk.to_vec().into()),
            };
            let at = (k * block) as i64 * 1_000_000_000 / i64::from(RATE);
            append(w.as_mut(), |w| w.append_audio(&buf, at, 0))?;
        }
        w.finish(Some(seconds * 1_000 * MS))
            .map_err(|e| e.to_string())?;
        Ok((file, samples.len() as u64))
    }

    fn build(
        dir: &Path,
        now: &LocalDateTime,
        title: &str,
        seconds: i64,
        camera: bool,
        sctrk: bool,
        app_version: &str,
    ) -> Result<ProjectV1, String> {
        let main = SizePx { w: 1280, h: 720 };
        let cam = SizePx { w: 480, h: 480 };
        let mut last = String::new();
        for &kind in Kind::order(sctrk) {
            let tried = (|| -> Result<ProjectV1, String> {
                let (screen_file, screen_frames) =
                    write_video(dir, "screen-000", kind, main, seconds, main_frame)?;
                let (mic_file, mic_frames) = write_audio(dir, kind, seconds)?;
                let cam_track = if camera {
                    Some(write_video(
                        dir,
                        "camera",
                        kind,
                        cam,
                        seconds,
                        camera_frame,
                    )?)
                } else {
                    None
                };
                Ok(project(
                    now,
                    title,
                    seconds,
                    app_version,
                    kind,
                    (main, screen_file, screen_frames),
                    (mic_file, mic_frames),
                    cam_track.map(|(f, n)| (cam, f, n)),
                ))
            })();
            match tried {
                Ok(p) => return Ok(p),
                Err(e) => {
                    tracing::warn!(?kind, "demo project: {e}; trying the next writer");
                    if let Ok(rd) = std::fs::read_dir(dir.join("tracks")) {
                        for e in rd.flatten() {
                            let _ = std::fs::remove_file(e.path());
                        }
                    }
                    last = e;
                }
            }
        }
        Err(last)
    }

    fn video_info(size: SizePx) -> VideoInfo {
        video_info_at(size, FPS)
    }

    pub(crate) fn video_info_at(size: SizePx, fps: u32) -> VideoInfo {
        VideoInfo {
            size_px: size,
            nominal_fps: fps,
            vfr: true,
            keyframe_interval_s: 1.0,
            color: ColorInfo {
                primaries: "bt709".into(),
                transfer: "bt709".into(),
                matrix: "bt709".into(),
                range: "limited".into(),
                extra: Default::default(),
            },
            extra: Default::default(),
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn project(
        now: &LocalDateTime,
        title: &str,
        seconds: i64,
        app_version: &str,
        kind: Kind,
        (size, screen_file, screen_frames): (SizePx, String, u64),
        (mic_file, mic_frames): (String, u64),
        camera: Option<(SizePx, String, u64)>,
    ) -> ProjectV1 {
        let dur = seconds * 1_000 * MS;
        let mut p = ProjectV1::new_recording(
            sc_core::ids::new_id(),
            title.to_string(),
            sc_core::folder::rfc3339(now),
            app_version.to_string(),
            ClockKind::MachHost,
        );
        p.state = ProjectState::Finalized;
        p.recording.start_host_ns = 1_000 * MS;
        p.recording.stop_host_ns = Some(1_000 * MS + dur);
        p.recording.screen.fps_requested = FPS;
        p.recording.screen.resolution = Resolution::Native;
        p.recording.screen.cursor = false;
        p.recording.screen.click_highlight = false;
        p.recording
            .extra
            .insert("ios".into(), json!({"origin": "demo"}));
        p.recording.tracks.push(Track {
            id: "screen-000".into(),
            kind: TrackKind::Screen,
            segment_id: Some("s0".into()),
            take: None,
            file: screen_file,
            container: kind.container().into(),
            codec: kind.codec(false).into(),
            first_sample_offset_ns: 0,
            duration_ns: Some(dur),
            video: Some(video_info(size)),
            audio: None,
            device: None,
            health: health(screen_frames),
            fragment_interval_s: 1.0,
            extra: Default::default(),
        });
        p.recording.tracks.push(Track {
            id: "mic".into(),
            kind: TrackKind::Mic,
            segment_id: None,
            take: None,
            file: mic_file,
            container: kind.container().into(),
            codec: kind.codec(true).into(),
            first_sample_offset_ns: 0,
            duration_ns: Some(dur),
            video: None,
            audio: Some(AudioInfo {
                sample_rate: RATE,
                channels: 1,
                extra: Default::default(),
            }),
            device: None,
            health: health(mic_frames),
            fragment_interval_s: 1.0,
            extra: Default::default(),
        });
        p.recording.screen.segments.push(ScreenSegment {
            id: "s0".into(),
            track_id: "screen-000".into(),
            start_rec_ns: 0,
            end_rec_ns: Some(dur),
            start_reason: StartReason::RecordStart,
            end_reason: Some(EndReason::RecordStop),
            via: Via::OwnChooser,
            source: SourceDescriptor::Camera {
                device_id: "ios:demo".into(),
                device_name: Some("Demo pattern".into()),
            },
            frame_px: size,
            content_px: RectPx {
                x: 0,
                y: 0,
                w: size.w,
                h: size.h,
            },
            extra: Default::default(),
        });
        if let Some((cam, file, frames)) = camera {
            p.recording.tracks.push(Track {
                id: "camera".into(),
                kind: TrackKind::Camera,
                segment_id: None,
                take: None,
                file,
                container: kind.container().into(),
                codec: kind.codec(false).into(),
                first_sample_offset_ns: 0,
                duration_ns: Some(dur),
                video: Some(video_info(cam)),
                audio: None,
                device: None,
                health: health(frames),
                fragment_interval_s: 1.0,
                extra: Default::default(),
            });
            p.camera_layout.overlays.push(CameraOverlay {
                quarter_turns: 0,
                look: Default::default(),
                cutout: None,
                id: "cam0".into(),
                track_id: "camera".into(),
                keyframes: vec![super::default_camera_key()],
                extra: Default::default(),
            });
        }
        p.audio_mix.insert(
            "mic".into(),
            AudioMixEntry {
                gain_db: 0.0,
                muted: false,
                effect: None,
                extra: Default::default(),
            },
        );
        p.edl = sc_core::edit::edl_between_pauses(dur, &[]);
        p
    }
}
