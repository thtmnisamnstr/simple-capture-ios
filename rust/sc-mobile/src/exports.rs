//! The export sheet's back end: the Mac's store, options and estimate (`sc_export::store`,
//! desktop ADR-090) with the phone's formats. Starting is `EditorSession::start_export`.

use std::path::PathBuf;

use sc_core::folder::LocalDateTime;
use sc_export::settings::{AudioCodec, ExportSettings, Format, VideoCodec};
use sc_export::store::{
    availability, delete_preset, estimate, format_key as key, options, remember, save_preset,
};
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, arg, lock, opt_arg};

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
        remember(&self.data_dir, settings)
    }

    pub fn export_action(&self, action: &str, args: &Value) -> Reply {
        match action {
            "export_options" => {
                let dir = self.export_dir(args)?;
                self.editor_save_now();
                let project = sc_core::project::ProjectV1::load(&dir).map_err(|e| e.to_string())?;
                let available = availability(
                    |v, _| matches!(v, VideoCodec::H264 | VideoCodec::Hevc),
                    false,
                );
                Ok(options(
                    &project,
                    &dir,
                    &self.data_dir,
                    available,
                    Some(&PHONE_FORMATS),
                ))
            }
            "export_estimate" => {
                let settings: ExportSettings = arg(args, "settings")?;
                let dir = self
                    .editor_dir()
                    .ok_or("no project is open in the editor")?;
                self.editor_save_now();
                let project = sc_core::project::ProjectV1::load(&dir).map_err(|e| e.to_string())?;
                estimate(
                    &project,
                    &dir,
                    &settings,
                    opt_arg(args, "range")?,
                    opt_arg::<PathBuf>(args, "out_path")?,
                    LocalDateTime::now(),
                    Some(&phone_format_ok),
                )
            }
            "export_frame" => {
                let at: i64 = arg(args, "tl_ns")?;
                let dir = self
                    .editor_dir()
                    .ok_or("no project is open in the editor")?;
                self.editor_save_now();
                let gpu = lock(&self.editor.gpu);
                if !self.is_active() {
                    return Err("The app is in the background.".into());
                }
                let out = self.tmp_dir().join("frames");
                let _ = std::fs::remove_dir_all(&out);
                let decoder = self.decoder.clone();
                let file = sc_export::poster::save_frame(&dir, decoder, at, Some(&out), gpu)?;
                Ok(json!({ "path": file }))
            }
            "export_preset_save" => {
                let name: String = arg(args, "name")?;
                let settings: ExportSettings = arg(args, "settings")?;
                Ok(json!(save_preset(&self.data_dir, name, settings)?))
            }
            "export_preset_delete" => {
                let name: String = arg(args, "name")?;
                Ok(json!(delete_preset(&self.data_dir, &name)?))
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
