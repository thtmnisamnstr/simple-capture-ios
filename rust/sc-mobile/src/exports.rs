//! The export sheet's back end (desktop engine/app/src/exports.rs): settings remembered per
//! format, named presets, what the phone can encode and an estimate before starting. Starting is
//! `EditorSession::start_export`.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

use sc_core::folder::LocalDateTime;
use sc_export::plan::{ExportRequest, estimate, output_size, plan, reference};
use sc_export::settings::{AudioCodec, ExportSettings, Format, VideoCodec, less_compatible};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, arg, opt_arg};

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct ExportStore {
    pub last_format: Option<Format>,
    pub per_format: BTreeMap<String, ExportSettings>,
    pub presets: Vec<NamedSettings>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct NamedSettings {
    pub name: String,
    pub settings: ExportSettings,
}

fn key(f: Format) -> String {
    serde_json::to_value(f)
        .ok()
        .and_then(|v| v.as_str().map(str::to_string))
        .unwrap_or_default()
}

fn store_path(data: &Path) -> PathBuf {
    data.join("export.json")
}

pub fn load(data: &Path) -> ExportStore {
    std::fs::read(store_path(data))
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default()
}

pub(crate) fn save(data: &Path, s: &ExportStore) -> Result<(), String> {
    let bytes = serde_json::to_vec_pretty(s).map_err(|e| e.to_string())?;
    sc_core::fsio::atomic_write(&store_path(data), &bytes).map_err(|e| e.to_string())
}

/// The formats the phone writes (docs/PLAN.md G.2): MP4 and MOV with H.264 or HEVC and AAC
/// (or no sound), and GIF.
pub const PHONE_FORMATS: [Format; 3] = [Format::Mp4, Format::Mov, Format::Gif];

pub fn phone_format_ok(s: &ExportSettings) -> Result<(), String> {
    let ok = match s.format {
        Format::Mp4 | Format::Mov => {
            matches!(s.video, VideoCodec::H264 | VideoCodec::Hevc)
                && matches!(s.audio, AudioCodec::Aac | AudioCodec::None)
        }
        Format::Gif => s.video == VideoCodec::Gif,
        Format::Webm | Format::Webp => false,
    };
    if ok {
        Ok(())
    } else {
        Err(format!(
            "This iPhone or iPad can't export {} with {} video and {} sound. Choose MP4 or MOV \
             (H.264 or HEVC) or GIF.",
            key(s.format),
            serde_json::to_value(s.video)
                .ok()
                .and_then(|v| v.as_str().map(str::to_string))
                .unwrap_or_default(),
            serde_json::to_value(s.audio)
                .ok()
                .and_then(|v| v.as_str().map(str::to_string))
                .unwrap_or_default(),
        ))
    }
}

/// The desktop shape; every encoder on the phone is AVFoundation's, so `best` and `fast` agree.
fn availability() -> Value {
    let mut video = serde_json::Map::new();
    for v in [
        VideoCodec::H264,
        VideoCodec::Hevc,
        VideoCodec::Av1,
        VideoCodec::Vp9,
        VideoCodec::Vp8,
        VideoCodec::Prores,
        VideoCodec::Webp,
    ] {
        let k = serde_json::to_value(v).unwrap_or(Value::Null);
        let on = matches!(v, VideoCodec::H264 | VideoCodec::Hevc);
        video.insert(
            k.as_str().unwrap_or("").into(),
            json!({ "best": on, "fast": on }),
        );
    }
    json!({ "video": video, "gifski": false })
}

impl Engine {
    /// The project for `export_options`: `args.name` in the library, else the open editor's.
    fn export_dir(&self, args: &Value) -> Result<PathBuf, String> {
        if args.get("name").is_some_and(|n| !n.is_null()) {
            return self.library_dir(args);
        }
        self.editor_dir()
            .ok_or_else(|| "no project is open in the editor".into())
    }

    pub(crate) fn remember_export_settings(&self, settings: &ExportSettings) -> Result<(), String> {
        let mut store = load(&self.data_dir);
        store.last_format = Some(settings.format);
        store
            .per_format
            .insert(key(settings.format), settings.clone());
        save(&self.data_dir, &store)
    }

    pub fn export_action(&self, action: &str, args: &Value) -> Reply {
        match action {
            "export_options" => {
                let dir = self.export_dir(args)?;
                let project = sc_core::project::ProjectV1::load(&dir).map_err(|e| e.to_string())?;
                let (refsize, ratio) = reference(&project);
                Ok(json!({
                    "store": load(&self.data_dir),
                    "available": availability(),
                    "formats": PHONE_FORMATS,
                    "recording_fps": project.recording.screen.fps_requested,
                    "reference": refsize,
                    "ratio": [ratio.num, ratio.den],
                    "default_dir": dir.parent(),
                }))
            }
            "export_estimate" => {
                let settings: ExportSettings = arg(args, "settings")?;
                phone_format_ok(&settings.clone().normalized())?;
                let dir = self
                    .editor_dir()
                    .ok_or("no project is open in the editor")?;
                self.editor_save_now();
                let project = sc_core::project::ProjectV1::load(&dir).map_err(|e| e.to_string())?;
                let req = ExportRequest {
                    project_dir: dir.clone(),
                    settings: settings.clone(),
                    out_path: opt_arg::<PathBuf>(args, "out_path")?,
                    canvas: None,
                };
                let p = plan(&project, &req, LocalDateTime::now()).map_err(|e| e.to_string())?;
                let e = estimate(&p);
                let vt_limit = settings.encoder == sc_export::settings::Encoder::Fast
                    && settings.video == VideoCodec::H264
                    && p.canvas.w.max(p.canvas.h) > 4096;
                Ok(json!({
                    "canvas": p.canvas,
                    "fps": p.fps,
                    "frames": p.frames,
                    "duration_ns": p.duration_ns,
                    "file": p.out_path,
                    "bytes_low": e.bytes_low,
                    "bytes_high": e.bytes_high,
                    "seconds": e.seconds,
                    "audio": p.audio,
                    "less_compatible": less_compatible(settings.format, settings.video, settings.audio),
                    "too_large_for_fast": vt_limit,
                    "size_preview": output_size(&project, &settings),
                }))
            }
            "export_preset_save" => {
                let name: String = arg(args, "name")?;
                let settings: ExportSettings = arg(args, "settings")?;
                let mut store = load(&self.data_dir);
                store.presets.retain(|p| p.name != name);
                store.presets.push(NamedSettings { name, settings });
                save(&self.data_dir, &store)?;
                Ok(json!(store))
            }
            "export_preset_delete" => {
                let name: String = arg(args, "name")?;
                let mut store = load(&self.data_dir);
                store.presets.retain(|p| p.name != name);
                save(&self.data_dir, &store)?;
                Ok(json!(store))
            }
            other => Err(format!("unknown export action {other:?}")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_phone_writes_mp4_mov_and_gif_only() {
        for f in [Format::Mp4, Format::Gif] {
            assert!(
                phone_format_ok(&ExportSettings::for_format(f)).is_ok(),
                "{f:?}"
            );
        }
        let mut mov = ExportSettings::for_format(Format::Mov);
        assert!(
            phone_format_ok(&mov).is_err(),
            "the desktop MOV default is ProRes"
        );
        mov.video = VideoCodec::Hevc;
        mov.audio = AudioCodec::Aac;
        assert!(phone_format_ok(&mov).is_ok());
        for f in [Format::Webm, Format::Webp] {
            assert!(
                phone_format_ok(&ExportSettings::for_format(f)).is_err(),
                "{f:?}"
            );
        }
        let mut s = ExportSettings::for_format(Format::Mp4);
        s.video = VideoCodec::Av1;
        assert!(phone_format_ok(&s).is_err());
        s.video = VideoCodec::Hevc;
        s.audio = AudioCodec::Opus;
        assert!(phone_format_ok(&s).is_err());
        s.audio = AudioCodec::None;
        assert!(phone_format_ok(&s).is_ok());
    }
}
