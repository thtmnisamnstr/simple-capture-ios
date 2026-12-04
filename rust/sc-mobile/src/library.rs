//! The recordings in the projects folder, newest first (desktop engine/app/src/library.rs).

use std::path::{Path, PathBuf};

use sc_core::project::{ProjectState, ProjectV1};
use serde::Serialize;

/// The folder inside the Library where copied-in projects are staged before they land.
pub const INCOMING: &str = ".sc-incoming";

#[derive(Debug, Clone, Serialize)]
pub struct ProjectSummary {
    pub dir: PathBuf,
    pub title: String,
    pub created_at: String,
    pub state: ProjectState,
    pub duration_ns: Option<i64>,
    pub edited_ns: i64,
    pub bytes: u64,
    pub has_camera: bool,
    pub modified_s: u64,
    /// What the crash recovery dropped and noted, for recovered and damaged recordings.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub recovery: Option<serde_json::Value>,
    /// A Mac copied this project over the device link (docs/PLAN.md G.5 `done`): the folder holds
    /// [`ON_MAC_MARKER`]. Written only when true, so older readers see no change.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub on_mac: bool,
    /// Why the folder's project.json can't be read (damaged, or made by a newer version). Such a
    /// folder is still listed so it can be deleted.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub unreadable: Option<String>,
}

/// The file the phone's link service writes into a project folder when a Mac reports `done`
/// (`app/Sources/Link`). Its name starts with a dot, so the link never sends it.
pub const ON_MAC_MARKER: &str = ".on-mac.json";

fn folder_bytes(dir: &Path) -> u64 {
    let mut total = 0;
    let mut stack = vec![dir.to_path_buf()];
    while let Some(d) = stack.pop() {
        let Ok(rd) = std::fs::read_dir(&d) else {
            continue;
        };
        for e in rd.flatten() {
            match e.metadata() {
                Ok(m) if m.is_dir() => stack.push(e.path()),
                Ok(m) => total += m.len(),
                Err(_) => {}
            }
        }
    }
    total
}

fn modified_s(path: &Path) -> u64 {
    std::fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_secs())
}

pub fn summarize(dir: &Path) -> Option<ProjectSummary> {
    ProjectV1::load(dir).ok().map(|p| summary_of(dir, &p))
}

fn summary_of(dir: &Path, p: &ProjectV1) -> ProjectSummary {
    ProjectSummary {
        dir: dir.to_path_buf(),
        title: p.title.clone(),
        created_at: p.created_at.clone(),
        state: p.state,
        duration_ns: p.duration_ns(),
        edited_ns: sc_player::timeline_doc(p).duration(),
        bytes: folder_bytes(dir),
        has_camera: p
            .recording
            .tracks
            .iter()
            .any(|t| t.kind == sc_core::project::TrackKind::Camera),
        modified_s: modified_s(&dir.join(ProjectV1::FILE_NAME)),
        recovery: p.recording.extra.get("recovery").cloned(),
        on_mac: dir.join(ON_MAC_MARKER).is_file(),
        unreadable: None,
    }
}

/// Why `dir`'s project.json can't be loaded, in words for the Library.
fn unreadable_reason(dir: &Path, err: &sc_core::Error) -> String {
    let newer = std::fs::read(dir.join(ProjectV1::FILE_NAME))
        .ok()
        .and_then(|b| serde_json::from_slice::<serde_json::Value>(&b).ok())
        .and_then(|v| v.get("schema_version").and_then(serde_json::Value::as_u64))
        .is_some_and(|v| v > u64::from(ProjectV1::SCHEMA_VERSION));
    if newer {
        "This recording was made by a newer version of simple-capture.".into()
    } else if !dir.join(ProjectV1::FILE_NAME).is_file() {
        "This recording has no project.json.".into()
    } else {
        format!("This recording can't be read: {err}")
    }
}

/// A Library entry for a project folder that does not load: named after its folder, dated by
/// its last change, with nothing to open.
fn unreadable(dir: &Path, err: &sc_core::Error) -> ProjectSummary {
    let name = dir.file_name().and_then(|n| n.to_str()).unwrap_or_default();
    let modified = modified_s(dir);
    let when = sc_core::folder::LocalDateTime::from_unix(i64::try_from(modified).unwrap_or(0), 0);
    ProjectSummary {
        dir: dir.to_path_buf(),
        title: name
            .strip_suffix(sc_core::folder::PROJECT_SUFFIX)
            .unwrap_or(name)
            .to_string(),
        created_at: sc_core::folder::rfc3339(&when),
        state: ProjectState::Damaged,
        duration_ns: None,
        edited_ns: 0,
        bytes: folder_bytes(dir),
        has_camera: false,
        modified_s: modified,
        recovery: None,
        on_mac: dir.join(ON_MAC_MARKER).is_file(),
        unreadable: Some(unreadable_reason(dir, err)),
    }
}

/// [`summarize`], or an [`unreadable`] entry when the project does not load.
fn summarize_any(dir: &Path) -> ProjectSummary {
    match ProjectV1::load(dir) {
        Ok(p) => summary_of(dir, &p),
        Err(e) => unreadable(dir, &e),
    }
}

/// Every project folder directly inside `root`, newest first, including folders whose project
/// does not load (marked `unreadable`). The `.sc-incoming` staging folder is never listed.
pub fn list(root: &Path) -> Vec<ProjectSummary> {
    let Ok(rd) = std::fs::read_dir(root) else {
        return Vec::new();
    };
    let mut out: Vec<ProjectSummary> = rd
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.file_name().is_some_and(|n| n != INCOMING))
        .filter(|p| sc_core::folder::is_project_dir(p))
        .map(|p| summarize_any(&p))
        .collect();
    out.sort_by(|a, b| b.created_at.cmp(&a.created_at).then(b.dir.cmp(&a.dir)));
    out
}

/// The newest project that can be edited (readable and not still recording).
pub fn latest_editable(root: &Path) -> Option<PathBuf> {
    list(root)
        .into_iter()
        .find(|s| s.unreadable.is_none() && s.state != ProjectState::Recording)
        .map(|s| s.dir)
}

/// A small picture of the composed video (screen, camera and background) at one second or a
/// third of the way in, cached in the project's thumbs folder.
pub fn poster(
    dir: &Path,
    decoder: std::sync::Arc<dyn sc_platform::Decoder>,
) -> Result<std::path::PathBuf, String> {
    let file = dir.join("thumbs").join("poster-v1.png");
    if file.is_file() {
        return Ok(file);
    }
    let project = ProjectV1::load(dir).map_err(|e| e.to_string())?;
    let (_, ratio) = sc_export::plan::reference(&project);
    let w = 480u32;
    let h = ((f64::from(w) / ratio.as_f64()).round() as u32).max(2) & !1;
    let mut r = sc_export::recipe::FrameRenderer::new(
        &project,
        dir,
        decoder,
        sc_geometry::SizePx { w, h },
        sc_render::Backend::Auto,
        sc_render::OutputFormat::Rgba8,
    )
    .map_err(|e| e.to_string())?;
    let len = sc_player::timeline_doc(&project).duration();
    let at = (len / 3).clamp(0, 1_000_000_000);
    let frame = r.render(at).map_err(|e| e.to_string())?.0;
    let png = sc_text::encode_png(&sc_core::image::RgbaImage {
        size: frame.size,
        stride: frame.size.w as usize * 4,
        data: frame.data,
    })
    .map_err(|e| e.to_string())?;
    std::fs::create_dir_all(dir.join("thumbs")).map_err(|e| e.to_string())?;
    sc_core::fsio::atomic_write(&file, &png).map_err(|e| e.to_string())?;
    Ok(file)
}

/// A project a Mac sent, now in the Library (ADR-059).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Landed {
    pub dir: PathBuf,
    pub name: String,
    /// The Library already had this project with the same content; nothing was added.
    pub already: bool,
}

/// The files of a project folder that a copy carries: relative path and size, without dot
/// files, `.lock` and `thumbs/` (as the device link sends them).
fn content(dir: &Path) -> Vec<(String, u64)> {
    let mut out = Vec::new();
    let mut stack = vec![(dir.to_path_buf(), String::new())];
    while let Some((d, rel)) = stack.pop() {
        let Ok(rd) = std::fs::read_dir(&d) else {
            continue;
        };
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().into_owned();
            if name.starts_with('.') || (rel.is_empty() && name == "thumbs") {
                continue;
            }
            let path = if rel.is_empty() {
                name.clone()
            } else {
                format!("{rel}/{name}")
            };
            match e.metadata() {
                Ok(m) if m.is_dir() => stack.push((e.path(), path)),
                Ok(m) => out.push((path, m.len())),
                Err(_) => {}
            }
        }
    }
    out.sort();
    out
}

fn same_content(a: &Path, b: &Path) -> bool {
    content(a) == content(b)
        && std::fs::read(a.join(ProjectV1::FILE_NAME)).ok()
            == std::fs::read(b.join(ProjectV1::FILE_NAME)).ok()
}

/// A free folder name in `root`: `name`, else `<stem> 2.sc`, `<stem> 3.sc`, ….
pub(crate) fn free_folder_name(root: &Path, name: &str) -> String {
    if !root.join(name).exists() {
        return name.to_string();
    }
    let stem = name
        .strip_suffix(sc_core::folder::PROJECT_SUFFIX)
        .unwrap_or(name);
    (2..)
        .map(|n| format!("{stem} {n}{}", sc_core::folder::PROJECT_SUFFIX))
        .find(|c| !root.join(c).exists())
        .unwrap_or_else(|| name.to_string())
}

/// Moves a project folder a Mac sent (`staged`, every file already verified) into the Library
/// as `name` (ADR-059). The project must load and have every track file. When the Library has
/// a project with the same id and the same content, nothing is added (`already`); with the same
/// id and other content the copy gets a fresh id. Never overwrites or merges.
pub fn land(root: &Path, staged: &Path, name: &str) -> Result<Landed, String> {
    let named = !name.contains(['/', '\\', '\0'])
        && name.len() > sc_core::folder::PROJECT_SUFFIX.len()
        && name.ends_with(sc_core::folder::PROJECT_SUFFIX)
        && !name.starts_with('.');
    if !named {
        return Err(format!("{name:?} is not a project folder name"));
    }
    let mut project =
        ProjectV1::load(staged).map_err(|e| format!("the project can't be read: {e}"))?;
    let missing = project.missing_files(staged);
    if !missing.is_empty() {
        return Err(format!("the project is missing {}", missing.join(", ")));
    }
    let twin = list(root)
        .into_iter()
        .filter(|s| s.unreadable.is_none())
        .find(|s| ProjectV1::load(&s.dir).is_ok_and(|p| p.id == project.id));
    if let Some(t) = twin {
        if same_content(staged, &t.dir) {
            let _ = std::fs::remove_dir_all(staged);
            let name = t
                .dir
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            return Ok(Landed {
                dir: t.dir,
                name,
                already: true,
            });
        }
        project.id = sc_core::ids::new_id();
        project
            .save(staged)
            .map_err(|e| format!("write project.json: {e}"))?;
    }
    let free = free_folder_name(root, name);
    let dir = root.join(&free);
    std::fs::rename(staged, &dir).map_err(|e| format!("move into the Library: {e}"))?;
    Ok(Landed {
        dir,
        name: free,
        already: false,
    })
}

/// `name` names a project folder directly inside `root` (no separators, drive prefixes or `..`).
pub fn project_in(root: &Path, name: &str) -> Option<std::path::PathBuf> {
    let ok = !name.is_empty()
        && !name.contains(['/', '\\', '\0'])
        && !(cfg!(windows) && name.contains(':'))
        && name != ".."
        && name != ".";
    if !ok {
        return None;
    }
    let dir = root.join(name);
    (dir.parent() == Some(root) && sc_core::folder::is_project_dir(&dir)).then_some(dir)
}

#[cfg(test)]
mod tests {
    use super::*;
    use sc_core::time::ClockKind;

    #[test]
    fn on_mac_follows_the_marker_and_is_left_out_when_false() {
        let dir = std::env::temp_dir().join(format!(
            "sc-mobile-on-mac-{}-{:?}.sc",
            std::process::id(),
            std::thread::current().id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).expect("dir");
        let mut p = ProjectV1::new_recording(
            "00000000-0000-4000-8000-0000000000aa".into(),
            "On Mac".into(),
            "2026-12-01T10:00:00+00:00".into(),
            "0.1.0-test".into(),
            ClockKind::MachHost,
        );
        p.state = ProjectState::Finalized;
        p.save(&dir).expect("save");

        let v = serde_json::to_value(summarize(&dir).expect("summary")).expect("json");
        assert!(
            v.get("on_mac").is_none(),
            "absent until a Mac copied it: {v}"
        );

        std::fs::write(dir.join(ON_MAC_MARKER), b"{}").expect("marker");
        let v = serde_json::to_value(summarize(&dir).expect("summary")).expect("json");
        assert_eq!(v["on_mac"], serde_json::json!(true));
        assert!(ON_MAC_MARKER.starts_with('.'), "dot files are never sent");

        std::fs::remove_dir_all(&dir).expect("cleanup");
    }

    fn scratch() -> PathBuf {
        let d = std::env::temp_dir().join(format!("sc-library-{}", sc_core::ids::new_id()));
        std::fs::create_dir_all(&d).expect("scratch");
        d
    }

    fn project(root: &Path, name: &str, created_at: &str) -> PathBuf {
        let dir = root.join(name);
        std::fs::create_dir_all(&dir).expect("dir");
        let mut p = ProjectV1::new_recording(
            sc_core::ids::new_id(),
            "Fine".into(),
            created_at.into(),
            "0.1.0".into(),
            ClockKind::MachHost,
        );
        p.state = ProjectState::Finalized;
        p.save(&dir).expect("save");
        dir
    }

    #[test]
    fn folders_that_do_not_load_stay_listed_as_unreadable() {
        let root = scratch();
        let ok = project(
            &root,
            "2026-12-01 10.00.00 Fine.sc",
            "2026-12-01T10:00:00+00:00",
        );
        let newer = root.join("2026-12-02 09.00.00 Newer.sc");
        std::fs::create_dir_all(&newer).expect("newer");
        std::fs::write(
            newer.join(ProjectV1::FILE_NAME),
            br#"{"schema_version": 2, "id": "x"}"#,
        )
        .expect("newer json");
        let broken = root.join("Broken.sc");
        std::fs::create_dir_all(&broken).expect("broken");
        std::fs::write(broken.join(ProjectV1::FILE_NAME), b"{ not json").expect("broken json");
        std::fs::create_dir_all(root.join(INCOMING).join("abc.part")).expect("incoming");
        std::fs::write(root.join(INCOMING).join(ProjectV1::FILE_NAME), b"{}").expect("decoy");

        let items = list(&root);
        assert_eq!(items.len(), 3, "{items:?}");
        let by = |d: &Path| items.iter().find(|i| i.dir == d).expect("listed");
        assert_eq!(by(&ok).unreadable, None);
        assert_eq!(
            by(&newer).unreadable.as_deref(),
            Some("This recording was made by a newer version of simple-capture.")
        );
        assert_eq!(by(&newer).title, "2026-12-02 09.00.00 Newer");
        let b = by(&broken);
        assert!(
            b.unreadable
                .as_deref()
                .is_some_and(|w| w.starts_with("This recording can't be read")),
            "{b:?}"
        );
        assert_eq!(b.title, "Broken");
        assert!(b.bytes > 0);
        let json = serde_json::to_value(b).expect("json");
        assert!(json["unreadable"].is_string());
        assert!(
            serde_json::to_value(by(&ok))
                .expect("json")
                .get("unreadable")
                .is_none()
        );
        assert_eq!(latest_editable(&root), Some(ok));
        let _ = std::fs::remove_dir_all(&root);
    }
}
