//! The recordings in the projects folder, newest first (desktop engine/app/src/library.rs).

use std::path::{Path, PathBuf};

use sc_core::project::{ProjectState, ProjectV1};
use serde::Serialize;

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

pub fn summarize(dir: &Path) -> Option<ProjectSummary> {
    let p = ProjectV1::load(dir).ok()?;
    let modified_s = std::fs::metadata(dir.join(ProjectV1::FILE_NAME))
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map_or(0, |d| d.as_secs());
    Some(ProjectSummary {
        dir: dir.to_path_buf(),
        title: p.title.clone(),
        created_at: p.created_at.clone(),
        state: p.state,
        duration_ns: p.duration_ns(),
        edited_ns: sc_player::timeline_doc(&p).duration(),
        bytes: folder_bytes(dir),
        has_camera: p
            .recording
            .tracks
            .iter()
            .any(|t| t.kind == sc_core::project::TrackKind::Camera),
        modified_s,
        recovery: p.recording.extra.get("recovery").cloned(),
        on_mac: dir.join(ON_MAC_MARKER).is_file(),
    })
}

/// Every project folder directly inside `root`, newest first.
pub fn list(root: &Path) -> Vec<ProjectSummary> {
    let Ok(rd) = std::fs::read_dir(root) else {
        return Vec::new();
    };
    let mut out: Vec<ProjectSummary> = rd
        .flatten()
        .map(|e| e.path())
        .filter(|p| sc_core::folder::is_project_dir(p))
        .filter_map(|p| summarize(&p))
        .collect();
    out.sort_by(|a, b| b.created_at.cmp(&a.created_at).then(b.dir.cmp(&a.dir)));
    out
}

/// The newest project that can be edited (not still recording).
pub fn latest_editable(root: &Path) -> Option<PathBuf> {
    list(root)
        .into_iter()
        .find(|s| s.state != ProjectState::Recording)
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
}
