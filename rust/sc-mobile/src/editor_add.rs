//! Adding to the open project from outside (desktop engine/app/src/editor_add.rs): pictures
//! (ADR-121), music (ADR-122), other recordings, whole or in part (ADR-124), videos over the video
//! (ADR-129), sound effects (ADR-131) and stickers (ADR-134). Swift hands over files it may read;
//! each addition is one undo step. Speech is in `editor_speech`.

use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};

use sc_core::edit::EditOp;
use sc_core::films::join_film;
use sc_core::join::{Incoming, Only};
use sc_core::pictures::Picture;
use sc_core::project::{ProjectV1, TrackKind};
use sc_core::sounds::VoiceFile;
use sc_core::takes::{Joined, effect_again, effect_track, join_effect, join_sound};
use sc_export::{film, sound};
use sc_geometry::SizePx;
use sc_platform::WriterFactory;
use serde::Deserialize;
use serde_json::{Value, json};

use crate::editor::Session;
use crate::engine::{Engine, Reply, arg, lock, opt_arg as opt};

/// Where a sound is written, inside its project, until it is part of it.
const ADDING_DIR: &str = ".adding";
const STICKER_SIZE: f64 = 0.35;
/// Two additions at once would take the same file names.
static ADDING: Mutex<()> = Mutex::new(());

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "snake_case")]
enum Part {
    All,
    Screen,
    Camera,
    Sound,
}

pub fn sweep(project_dir: &Path) {
    let _ = std::fs::remove_dir_all(project_dir.join(ADDING_DIR));
}

/// The size of the picture `src`, once it can be read.
fn picture_size(src: &Path) -> Result<SizePx, String> {
    let read = std::fs::read(src).map_err(|e| e.to_string());
    let read = read.and_then(|b| sc_text::decode_image(&b).map_err(|e| e.to_string()));
    let img = read.map_err(|e| format!("This picture can't be read. {e}"))?;
    Ok(img.size)
}

/// The latest a sound can start in `s`.
fn room_for_sound(s: &Session) -> i64 {
    (s.duration() - sc_core::sounds::MIN_SOUND_NS).max(0)
}

/// AVFoundation's; a host without it writes the synthetic format.
pub(crate) fn writers() -> Arc<dyn WriterFactory> {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return sc_av_apple::writers();
    #[cfg(not(any(target_os = "macos", target_os = "ios")))]
    Arc::new(sc_platform::synthetic::SctrkWriterFactory)
}

impl Engine {
    pub(crate) fn editor_add(self: &Arc<Self>, action: &str, args: &Value) -> Reply {
        match action {
            "add_picture" => self.add_picture(&arg::<PathBuf>(args, "path")?),
            // Only into the project's folder, for an edit that is about to name it.
            "add_asset" => {
                let path: PathBuf = arg(args, "path")?;
                picture_size(&path)?;
                let dir = self.with_session(|s| Ok(s.dir.clone()))?;
                let file = sc_core::pictures::copy_asset(&path, &dir).map_err(|e| e.to_string())?;
                Ok(json!({ "file": file }))
            }
            "add_sticker" => self.add_sticker(&arg::<String>(args, "id")?),
            "add_effect" => self.add_effect(&arg::<String>(args, "id")?),
            "add_video" => {
                let name: String = opt(args, "name")?.unwrap_or_default();
                self.add_video(
                    &arg::<PathBuf>(args, "path")?,
                    &arg::<PathBuf>(args, "video")?,
                    &name.chars().take(100).collect::<String>(),
                    arg(args, "at_tl_ns")?,
                )
            }
            "add_music" => {
                let path: PathBuf = arg(args, "path")?;
                let name: String = opt(args, "name")?.unwrap_or_default();
                let name: String = name.chars().take(100).collect();
                self.add_sound(TrackKind::Music, &name, None, |out, stop| {
                    sound::from_file(&*self.decoder, &*writers(), &path, out, stop)
                })
            }
            "add_recording" => self.add_recording(
                &self.library_dir(args)?,
                opt(args, "part")?.unwrap_or(Part::All),
                arg(args, "at_tl_ns")?,
            ),
            other => Err(format!("unknown editor action {other:?}")),
        }
    }

    /// The editor's state after an addition, with what was added so the app can select it.
    pub(crate) fn added(&self, what: Value) -> Reply {
        let mut v = self.editor_state()?;
        v["added"] = what;
        Ok(v)
    }

    fn add_picture(self: &Arc<Self>, src: &Path) -> Reply {
        let dir = self.with_session(|s| Ok(s.dir.clone()))?;
        let px = picture_size(src)?;
        let file = sc_core::pictures::copy_asset(src, &dir).map_err(|e| e.to_string())?;
        self.place_picture(&dir, file, px, |_| ())
    }

    /// A sticker or an emoji (desktop ADR-134).
    fn add_sticker(self: &Arc<Self>, sticker: &str) -> Reply {
        use sc_text::stickers::{SIDE, picture};
        let dir = self.with_session(|s| Ok(s.dir.clone()))?;
        let img = picture(sticker, SIDE).map_err(|e| e.to_string())?;
        let png = sc_text::encode_png(&img).map_err(|e| e.to_string())?;
        let _held = lock(&ADDING);
        let out = dir.join(ADDING_DIR);
        let made = out.join("sticker.png");
        let file = std::fs::create_dir_all(&out)
            .and_then(|()| std::fs::write(&made, png))
            .map_err(|e| format!("write {}: {e}", made.display()))
            .and_then(|()| sc_core::pictures::copy_asset(&made, &dir).map_err(|e| e.to_string()));
        sweep(&dir);
        self.place_picture(&dir, file?, img.size, |p| {
            p.size_norm = STICKER_SIZE;
            p.extra.insert("sticker".into(), sticker.into());
        })
    }

    /// Puts a picture that is in the project's folder at the playhead, over the others.
    fn place_picture(
        self: &Arc<Self>,
        dir: &Path,
        file: String,
        px: SizePx,
        change: impl FnOnce(&mut Picture),
    ) -> Reply {
        let id = self.with_session(|s| {
            if s.dir != dir {
                return Err("The project was closed first.".into());
            }
            let doc = s.history.doc();
            let mut item = Picture::new(file, px, s.playhead, doc.duration());
            item.layer = doc.pictures.iter().map(|p| p.layer + 1).max().unwrap_or(0);
            change(&mut item);
            let id = item.id.clone();
            s.history.seal();
            s.history
                .apply(&EditOp::UpsertPicture { item }, &s.limits, None)
                .map_err(|e| e.to_string())?;
            s.history.seal();
            self.doc_changed(s);
            Ok(id)
        })?;
        self.added(json!({ "picture": id }))
    }

    /// A video laid over the video (desktop ADR-129): `video` has the pictures of `src` as this
    /// device records them, which Swift wrote.
    fn add_video(self: &Arc<Self>, src: &Path, video: &Path, name: &str, at_tl: i64) -> Reply {
        let (id, dir, gone) = self.with_session(|s| Ok((s.id, s.dir.clone(), s.gone.0.clone())))?;
        let _held = lock(&ADDING);
        sweep(&dir);
        let out = dir.join(ADDING_DIR);
        std::fs::create_dir_all(&out).map_err(|e| format!("create {}: {e}", out.display()))?;
        let mut picture_id = None;
        let added = film::finish(
            &*self.decoder,
            &*writers(),
            (src, name),
            video.to_path_buf(),
            &out,
            &gone,
        )
        .map_err(|e| e.to_string())
        .and_then(|(film, first, px)| {
            let file = sc_core::pictures::copy_asset(&first, &dir).map_err(|e| e.to_string())?;
            self.join_open(id, |s| {
                let doc = s.history.doc();
                let mut item = Picture::new(file, px, at_tl, doc.duration());
                item.layer = doc.pictures.iter().map(|p| p.layer + 1).max().unwrap_or(0);
                let from = item.start_tl_ns;
                picture_id = Some(item.id.clone());
                join_film(&s.project, doc, s.limits.rec_len_ns, &dir, &film, item)
                    .map(|j| (j, from))
                    .map_err(|e| e.to_string())
            })
        });
        sweep(&dir);
        added?;
        self.added(json!({ "picture": picture_id }))
    }

    /// The sound effect `effect` (desktop ADR-131) at the playhead, from the project's own copy
    /// when it has one.
    fn add_effect(self: &Arc<Self>, effect: &str) -> Reply {
        sc_core::sfx::name(effect).ok_or("There is no such sound effect.")?;
        let (at, again) = self.with_session(|s| {
            let at = s.playhead.clamp(0, room_for_sound(s));
            let track = effect_track(&s.project, &s.dir, effect);
            let Some(item) = track.and_then(|t| effect_again(&s.project, t, at)) else {
                return Ok((at, None));
            };
            let id = item.id.clone();
            s.history.seal();
            s.history
                .apply(&EditOp::UpsertSound { item }, &s.limits, None)
                .map_err(|e| e.to_string())?;
            s.history.seal();
            self.doc_changed(s);
            Ok((at, Some(id)))
        })?;
        if again.is_some() {
            return self.added(json!({ "sound": again }));
        }
        self.add_made(
            Some(at),
            |out, _| sound::from_effect(&*writers(), effect, out),
            |s, dir, sound, at| {
                let (doc, len) = (s.history.doc(), s.limits.rec_len_ns);
                join_effect(&s.project, doc, len, dir, sound, effect, at)
            },
        )
    }

    /// Writes a sound with `make` and puts it at `at_tl`, or where the playhead is now.
    fn add_sound(
        self: &Arc<Self>,
        kind: TrackKind,
        name: &str,
        at_tl: Option<i64>,
        make: impl FnOnce(&Path, &AtomicBool) -> sc_platform::Result<VoiceFile>,
    ) -> Reply {
        self.add_made(at_tl, make, |s, dir, sound, at| {
            let (doc, len) = (s.history.doc(), s.limits.rec_len_ns);
            join_sound(&s.project, doc, len, dir, sound, kind, name, at)
        })
    }

    pub(crate) fn add_made(
        self: &Arc<Self>,
        at_tl: Option<i64>,
        make: impl FnOnce(&Path, &AtomicBool) -> sc_platform::Result<VoiceFile>,
        join: impl FnOnce(&Session, &Path, (&VoiceFile, &Path), i64) -> sc_core::Result<Joined>,
    ) -> Reply {
        let (id, dir, here, gone) = self.with_session(|s| {
            let here = sc_core::sounds::music_start(s.playhead, s.duration());
            Ok((s.id, s.dir.clone(), here, s.gone.0.clone()))
        })?;
        let _held = lock(&ADDING);
        sweep(&dir);
        let out = dir.join(ADDING_DIR);
        let mut sound_id = None;
        let added = make(&out, &gone)
            .map_err(|e| e.to_string())
            .and_then(|voice| {
                let from = voice
                    .path_in(&out)
                    .ok_or("The sound could not be written.")?;
                self.join_open(id, |s| {
                    let at = at_tl.unwrap_or(here).clamp(0, room_for_sound(s));
                    let sound = (&voice, from.as_path());
                    let joined = join(s, &dir, sound, at).map_err(|e| e.to_string())?;
                    sound_id = match &joined.op {
                        EditOp::UpsertSound { item } => Some(item.id.clone()),
                        EditOp::PlaceSounds { items, .. } => items.first().map(|s| s.id.clone()),
                        _ => None,
                    };
                    Ok((joined, at))
                })
            });
        sweep(&dir);
        added?;
        self.added(json!({ "sound": sound_id }))
    }

    fn add_recording(self: &Arc<Self>, from: &Path, part: Part, at_tl: i64) -> Reply {
        let _ = self.editor_pause();
        let (id, dir) = self.with_session(|s| Ok((s.id, s.dir.clone())))?;
        if from == dir {
            return Err("This recording is already open here.".into());
        }
        let title = ProjectV1::load(from).map_err(|e| e.to_string())?.title;
        let only = match part {
            Part::Sound => {
                return self.add_sound(TrackKind::Mic, &title, Some(at_tl), |out, stop| {
                    sound::from_recording(self.decoder.clone(), &*writers(), from, out, stop)
                });
            }
            Part::All => None,
            Part::Screen => Some(Only::Screen),
            Part::Camera => Some(Only::Camera),
        };
        let _held = lock(&ADDING);
        // Only now: what was added before this one took names of its own.
        let project = self.with_session(|s| Ok(s.project.clone()))?;
        let incoming = Incoming::copy(&project, &dir, from, only).map_err(|e| e.to_string())?;
        self.join_open(id, |s| {
            let at = at_tl.clamp(0, s.duration());
            incoming
                .join(&s.project, s.history.doc(), s.limits.rec_len_ns, &dir, at)
                .map(|j| (j, at))
                .map_err(|e| e.to_string())
        })?;
        self.added(json!({ "recording": title }))
    }
}
