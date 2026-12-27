//! The edit as files of its own (desktop ADR-125): Rust plans them and writes the sounds; Swift
//! writes each video from an [`ExportRun`], one after another.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Weak};

use sc_core::folder::LocalDateTime;
use sc_core::project::ProjectV1;
use sc_export::audio::mix_to_wav;
use sc_export::plan::ExportRequest;
use sc_export::separate::{Separate, separate};
use sc_export::settings::ExportSettings;

use crate::engine::Engine;
use crate::error::{ScError, ScResult};
use crate::events::EngineEvents;
use crate::export_run::{ExportRun, ExportStart, check_format};

/// The sheet follows the files itself.
struct Quiet;

impl EngineEvents for Quiet {
    fn on_event(&self, _name: String, _json: String) {}
}

#[derive(uniffi::Object)]
pub struct SeparateExport {
    engine: Arc<Engine>,
    project: ProjectV1,
    project_dir: PathBuf,
    files: Separate,
    canceled: AtomicBool,
    ended: AtomicBool,
}

impl SeparateExport {
    pub(crate) fn start(
        engine: &Arc<Engine>,
        project_dir: PathBuf,
        settings: ExportSettings,
        range: Option<(i64, i64)>,
    ) -> ScResult<Arc<SeparateExport>> {
        check_format(&settings)?;
        let failed = |e: String| ScError::msg(format!("export: {e}"));
        let project = ProjectV1::load(&project_dir).map_err(|e| failed(e.to_string()))?;
        let req = ExportRequest {
            project_dir: project_dir.clone(),
            settings,
            out_path: None,
            canvas: None,
            range,
        };
        let files =
            separate(&project, &req, LocalDateTime::now()).map_err(|e| failed(e.to_string()))?;
        std::fs::create_dir_all(&files.folder)
            .map_err(|e| failed(format!("create {}: {e}", files.folder.display())))?;
        let run = Arc::new(SeparateExport {
            engine: engine.clone(),
            project,
            project_dir: project_dir.clone(),
            files,
            canceled: AtomicBool::new(false),
            ended: AtomicBool::new(false),
        });
        let held: Arc<dyn std::any::Any + Send + Sync> = run.clone();
        engine.export_started(&project_dir, Arc::downgrade(&held));
        Ok(run)
    }

    fn end(&self) {
        if !self.ended.swap(true, Ordering::AcqRel) {
            self.engine.on_export_end();
        }
    }
}

impl Drop for SeparateExport {
    fn drop(&mut self) {
        self.end();
    }
}

#[uniffi::export]
impl SeparateExport {
    pub fn folder(&self) -> String {
        self.files.folder.to_string_lossy().into_owned()
    }

    /// Where each video goes, in the order to make them.
    pub fn videos(&self) -> Vec<String> {
        let paths = self.files.videos.iter().map(|v| &v.out_path);
        paths.map(|p| p.to_string_lossy().into_owned()).collect()
    }

    /// Of each video: they are equally long.
    pub fn frames(&self) -> u64 {
        self.files.videos.first().map_or(0, |v| v.frames)
    }

    pub fn start_video(&self, index: u32) -> ScResult<Arc<ExportRun>> {
        let p = self
            .files
            .videos
            .get(index as usize)
            .ok_or_else(|| ScError::msg("export: there is no such video"))?;
        ExportRun::from_plan(
            ExportStart {
                project_dir: self.project_dir.clone(),
                settings: p.settings.clone(),
                range: None,
                out_path: p.out_path.clone(),
                export_id: self.project_dir.to_string_lossy().into_owned(),
                decoder: self.engine.decoder.clone(),
                events: Arc::new(Quiet),
            },
            self.project.clone(),
            p,
        )
    }

    /// Writes the WAVs; call it from a background thread.
    pub fn write_sounds(&self) -> ScResult<()> {
        for s in &self.files.sounds {
            mix_to_wav(
                &self.project,
                &self.project_dir,
                self.engine.decoder.clone(),
                (self.files.start_ns, self.files.samples),
                Some(&s.tracks),
                &s.path,
                &self.canceled,
            )
            .map_err(|e| ScError::msg(e.to_string()))?;
        }
        Ok(())
    }

    /// Stops `write_sounds`; a video is canceled through its own run.
    pub fn cancel(&self) {
        self.canceled.store(true, Ordering::Release);
        self.end();
    }

    pub fn finish(&self) {
        self.end();
    }
}

/// An export that is still running, whatever it makes.
pub(crate) type Held = Weak<dyn std::any::Any + Send + Sync>;
