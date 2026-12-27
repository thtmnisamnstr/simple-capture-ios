//! What the controls for effects show and play (desktop engine/app/src/protocol.rs): a sticker, a
//! sound effect, a picture with each filter, the screen before any crop and the cover. Each is
//! written to a file for Swift to read.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use sc_core::project::ProjectV1;
use sc_export::cover;
use sc_export::settings::{ExportSettings, Format};
use sc_geometry::SizePx;
use sc_platform::{Decoder, Error, Result};
use serde_json::{Value, json};

use crate::editor_media::{Lane, lane_thumb_path, plain_id};
use crate::engine::{Engine, Reply, arg, lock, opt_arg as opt};

const STICKER_PX: u32 = 160;
/// Three times what the row of filters shows of each.
const LOOK_CELL: SizePx = SizePx { w: 216, h: 216 };

impl Engine {
    pub(crate) fn editor_effect_file(&self, action: &str, args: &Value) -> Reply {
        match action {
            "sticker_picture" => {
                let id: String = arg(args, "id")?;
                let name: String = id.bytes().map(|b| format!("{b:02x}")).collect();
                self.once(format!("sticker-{name}.png"), || {
                    sc_text::stickers::picture(&id, STICKER_PX)
                        .and_then(|p| sc_text::encode_png(&p))
                        .map_err(|e| e.to_string())
                })
            }
            "effect_sound" => {
                let id: String = arg(args, "id")?;
                let wav = || sc_core::sfx::wav(&id).ok_or("There is no such sound effect.".into());
                let known = sc_core::sfx::name(&id).is_some();
                self.once(
                    format!("sfx-{}.wav", if known { id.as_str() } else { "none" }),
                    wav,
                )
            }
            "looks_strip" => self.looks_strip(args),
            "whole_screen" => {
                let rec: i64 = arg(args, "rec_ns")?;
                let (dir, project) =
                    self.with_session(|s| Ok((s.dir.clone(), s.project.clone())))?;
                let img = sc_export::looks::whole(&project, &dir, self.decoder.clone(), rec.max(0))
                    .map_err(|e| e.to_string())?
                    .ok_or("Nothing was recorded there.")?;
                let png = sc_text::encode_png(&img).map_err(|e| e.to_string())?;
                self.put(&format!("whole-{rec}.png"), &png)
            }
            "cover" => {
                self.editor_save_now();
                let dir = self
                    .editor_dir()
                    .ok_or("no project is open in the editor")?;
                let gpu = self.gpu_now()?;
                let file = sc_export::poster::poster(&dir, self.decoder.clone(), gpu)?;
                Ok(json!({ "path": file }))
            }
            other => Err(format!("unknown editor action {other:?}")),
        }
    }

    fn gpu_now(&self) -> std::result::Result<std::sync::MutexGuard<'_, ()>, String> {
        let gpu = lock(&self.editor.gpu);
        if !self.is_active() {
            return Err("The app is in the background.".into());
        }
        Ok(gpu)
    }

    pub(crate) fn effect_file(&self, name: &str) -> PathBuf {
        self.tmp_dir().join("effects").join(name)
    }

    pub(crate) fn put(&self, name: &str, bytes: &[u8]) -> Reply {
        let dir = self.tmp_dir().join("effects");
        let file = dir.join(name);
        std::fs::create_dir_all(&dir)
            .map_err(|e| format!("create {}: {e}", dir.display()))
            .and_then(|()| sc_core::fsio::atomic_write(&file, bytes).map_err(|e| e.to_string()))?;
        Ok(json!({ "path": file }))
    }

    fn once(
        &self,
        name: String,
        make: impl FnOnce() -> std::result::Result<Vec<u8>, String>,
    ) -> Reply {
        let file = self.effect_file(&name);
        if file.is_file() {
            return Ok(json!({ "path": file }));
        }
        self.put(&name, &make()?)
    }

    /// The thumbnail `index` of `lane` (`screen`, `camera` or a take's id), or the picture `asset`
    /// of the project, as it is and with each filter side by side.
    fn looks_strip(&self, args: &Value) -> Reply {
        let dir = self.with_session(|s| Ok(s.dir.clone()))?;
        let file: PathBuf = if let Some(asset) = opt::<String>(args, "asset")? {
            let name = asset
                .strip_prefix("assets/")
                .filter(|n| !n.contains(['/', '\\']));
            dir.join("assets")
                .join(name.ok_or("There is no such picture.")?)
        } else {
            let lane: String = arg(args, "lane")?;
            let lane = match lane.as_str() {
                "screen" => Lane::Screen,
                "camera" => Lane::Camera,
                take if plain_id(take) => Lane::Take(take),
                _ => return Err("There is no such lane.".into()),
            };
            lane_thumb_path(&dir, lane, arg(args, "step_ms")?, arg(args, "index")?)
        };
        let bytes = std::fs::read(&file).map_err(|e| format!("read {}: {e}", file.display()))?;
        let img = sc_text::decode_image(&bytes).map_err(|e| e.to_string())?;
        let strip = {
            let _gpu = self.gpu_now()?;
            sc_export::looks::strip(&img, LOOK_CELL).map_err(|e| e.to_string())?
        };
        let png = sc_text::encode_png(&strip).map_err(|e| e.to_string())?;
        self.put("looks.png", &png)
    }
}

/// The project's cover as a JPEG of `size`, when it has one and `st` has a use for it. An export
/// goes on without a cover that can't be drawn.
pub(crate) fn cover_for(
    project: &ProjectV1,
    dir: &Path,
    decoder: Arc<dyn Decoder>,
    size: SizePx,
    st: &ExportSettings,
) -> Option<Vec<u8>> {
    if project.output.cover.is_none() || !(st.format == Format::Mp4 || st.cover_file) {
        return None;
    }
    cover::picture(project, dir, decoder, size)
        .and_then(|p| p.map(|p| cover::jpeg(&p)).transpose())
        .unwrap_or_else(|e| {
            tracing::warn!("the cover: {e}");
            None
        })
}

/// Puts `jpeg` inside the finished video `file`, unless that takes it past `most` bytes, and
/// beside it when `st` asks for that. The path of the one beside it.
pub(crate) fn add_cover(
    file: &Path,
    jpeg: &[u8],
    st: &ExportSettings,
    most: Option<u64>,
) -> Result<Option<PathBuf>> {
    if st.format == Format::Mp4 && !cover::embed(file, jpeg, most)? {
        tracing::info!("no room for the cover within the size limit");
    }
    if !st.cover_file {
        return Ok(None);
    }
    let beside = cover::path_beside(file)?;
    std::fs::write(&beside, jpeg)
        .map_err(|e| Error::Other(format!("{}: {e}", beside.display())))?;
    Ok(Some(beside))
}
