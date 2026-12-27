//! Adding to the open project from outside (desktop engine/app/src/editor_add.rs): pictures
//! (ADR-121), music (ADR-122) and other recordings, whole or in part (ADR-124). Swift hands over
//! files it may read; each addition is one undo step.

use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::{Arc, Mutex};

use sc_core::edit::EditOp;
use sc_core::join::{Incoming, Only};
use sc_core::pictures::Picture;
use sc_core::project::{ProjectV1, TrackKind};
use sc_core::sounds::VoiceFile;
use sc_core::takes::join_sound;
use sc_export::sound;
use sc_platform::WriterFactory;
use serde::Deserialize;
use serde_json::{Value, json};

use crate::engine::{Engine, Reply, arg, lock, opt_arg as opt};

/// Where a sound is written, inside its project, until it is part of it.
const ADDING_DIR: &str = ".adding";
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
    fn added(&self, what: Value) -> Reply {
        let mut v = self.editor_state()?;
        v["added"] = what;
        Ok(v)
    }

    fn add_picture(self: &Arc<Self>, src: &Path) -> Reply {
        let dir = self.with_session(|s| Ok(s.dir.clone()))?;
        let px = std::fs::read(src)
            .map_err(|e| e.to_string())
            .and_then(|b| sc_text::decode_image(&b).map_err(|e| e.to_string()))
            .map_err(|e| format!("This picture can't be read. {e}"))?
            .size;
        let file = sc_core::pictures::copy_asset(src, &dir).map_err(|e| e.to_string())?;
        let id = self.with_session(|s| {
            if s.dir != dir {
                return Err("The project was closed first.".into());
            }
            let doc = s.history.doc();
            let mut item = Picture::new(file, px, s.playhead, doc.duration());
            item.layer = doc.pictures.iter().map(|p| p.layer + 1).max().unwrap_or(0);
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

    /// Writes a sound with `make` and puts it at `at_tl`, or where the playhead is now.
    fn add_sound(
        self: &Arc<Self>,
        kind: TrackKind,
        name: &str,
        at_tl: Option<i64>,
        make: impl FnOnce(&Path, &AtomicBool) -> sc_platform::Result<VoiceFile>,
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
                    let room = (s.duration() - sc_core::sounds::MIN_SOUND_NS).max(0);
                    let at = at_tl.unwrap_or(here).clamp(0, room);
                    let joined = join_sound(
                        &s.project,
                        s.history.doc(),
                        s.limits.rec_len_ns,
                        &dir,
                        (&voice, from.as_path()),
                        kind,
                        name,
                        at,
                    )
                    .map_err(|e| e.to_string())?;
                    if let EditOp::UpsertSound { item } = &joined.op {
                        sound_id = Some(item.id.clone());
                    }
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
