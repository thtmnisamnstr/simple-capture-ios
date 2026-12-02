//! In-process export (docs/PLAN.md G.2 "Export runner"): Rust plans the export and renders
//! frames; Swift pulls them into AVAssetWriter or ImageIO.
//!
//! STUB: the types and signatures below are the contract. `ExportRun::start` is what
//! `EditorSession::start_export` calls after saving the project; the bodies are written by the
//! recording/export port.

use std::path::PathBuf;
use std::sync::Arc;

use sc_export::settings::ExportSettings;
use sc_platform::Decoder;

use crate::error::{ScError, ScResult};
use crate::events::EngineEvents;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ExportKind {
    Video,
    Gif,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ExportInfo {
    pub kind: ExportKind,
    pub width: u32,
    pub height: u32,
    pub fps: u32,
    pub frames: u64,
    pub has_audio: bool,
    pub sample_rate: u32,
    pub channels: u32,
    /// `"h264"` or `"hevc"` for video exports, `""` for GIF.
    pub video_codec: String,
    pub bitrate: u64,
    /// `"mp4"`, `"mov"` or `"gif"`.
    pub container: String,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct VideoFrame {
    pub index: u64,
    /// NV12: the Y plane (width × height bytes) then the interleaved CbCr plane
    /// (width × height / 2 bytes), BT.709 limited range, rows tightly packed.
    pub nv12: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AudioBlock {
    pub first_frame: u64,
    /// Interleaved little-endian f32, `channels` per frame.
    pub pcm_f32le: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct GifFrame {
    pub index: u64,
    pub delay_ms: u32,
    /// RGBA8, rows tightly packed.
    pub rgba: Vec<u8>,
}

/// What `EditorSession::start_export` hands over. The project is read from `project_dir`, which
/// the session has just saved.
pub struct ExportStart {
    pub project_dir: PathBuf,
    pub settings: ExportSettings,
    pub out_path: PathBuf,
    /// The id used in `export-state` / `export-progress` events (the project dir as a string, as
    /// on the desktop).
    pub export_id: String,
    pub decoder: Arc<dyn Decoder>,
    pub events: Arc<dyn EngineEvents>,
}

#[derive(uniffi::Object)]
pub struct ExportRun {
    _start: ExportStart,
}

impl ExportRun {
    /// Validates the format whitelist (G.2), plans and prepares rendering.
    pub fn start(start: ExportStart) -> ScResult<Arc<ExportRun>> {
        let _ = start;
        Err(ScError::msg("export_run::ExportRun::start is not implemented yet"))
    }
}

#[uniffi::export]
impl ExportRun {
    pub fn info(&self) -> ExportInfo {
        ExportInfo {
            kind: ExportKind::Video,
            width: 0,
            height: 0,
            fps: 0,
            frames: 0,
            has_audio: false,
            sample_rate: 48_000,
            channels: 2,
            video_codec: String::new(),
            bitrate: 0,
            container: String::new(),
        }
    }

    pub fn next_video(&self) -> ScResult<Option<VideoFrame>> {
        Err(ScError::msg("not implemented"))
    }

    pub fn next_audio(&self, max_frames: u32) -> ScResult<Option<AudioBlock>> {
        let _ = max_frames;
        Err(ScError::msg("not implemented"))
    }

    pub fn next_gif(&self) -> ScResult<Option<GifFrame>> {
        Err(ScError::msg("not implemented"))
    }

    pub fn restart(&self) {}

    pub fn cancel(&self) {}

    pub fn finish(&self, error: Option<String>) {
        let _ = error;
    }
}
