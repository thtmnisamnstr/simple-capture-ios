//! The Mac's Library listing (`sc_core::library`, desktop ADR-090) plus what only the phone has.

use std::path::Path;

pub use sc_core::library::{INCOMING, ProjectSummary, latest_editable, project_in};
use sc_core::project::ProjectV1;

/// The file the phone's link service writes into a project folder when a Mac reports `done`
/// (`app/Sources/Link`). Its name starts with a dot, so the link never sends it.
pub const ON_MAC_MARKER: &str = ".on-mac.json";

/// `on_mac` is written only when true, so older readers see no change.
fn with_on_mac(mut s: ProjectSummary) -> ProjectSummary {
    if s.dir.join(ON_MAC_MARKER).is_file() {
        s.extra
            .insert("on_mac".into(), serde_json::Value::Bool(true));
    }
    s
}

pub fn summarize(dir: &Path) -> Option<ProjectSummary> {
    sc_core::library::summarize(dir).map(with_on_mac)
}

/// Every project folder directly inside `root`, newest first, including folders whose project
/// does not load (marked `unreadable`), and whether two share an `id`. The `.sc-incoming` staging
/// folder is never listed.
pub fn scan(root: &Path) -> (Vec<ProjectSummary>, bool) {
    let (items, one_id_twice) = sc_core::library::scan(root);
    (items.into_iter().map(with_on_mac).collect(), one_id_twice)
}

/// The composed picture at timeline time `at_ns` (screen and background, framed as the editor
/// and exports frame them; no camera yet), its long side `long_side` pixels, written as a PNG to
/// `out`. Add Yourself shows it to place the bubble before recording (iOS ADR-084). Returns the
/// picture's size and where the screen landed on it.
pub fn compose_still(
    dir: &Path,
    decoder: std::sync::Arc<dyn sc_platform::Decoder>,
    out: &Path,
    long_side: u32,
    at_ns: i64,
    gpu: std::sync::MutexGuard<'_, ()>,
) -> Result<(sc_geometry::SizePx, Option<sc_geometry::RectPx>), String> {
    let project = ProjectV1::load(dir).map_err(|e| e.to_string())?;
    let (_, ratio) = sc_export::plan::reference(&project);
    let r = ratio.as_f64();
    let long = f64::from(long_side.max(2));
    let (w, h) = if r >= 1.0 {
        (long, long / r)
    } else {
        (long * r, long)
    };
    let even = |v: f64| ((v.round() as u32).max(2)) & !1;
    let size = sc_geometry::SizePx {
        w: even(w),
        h: even(h),
    };
    let mut renderer = sc_export::recipe::FrameRenderer::new(
        &project,
        dir,
        decoder,
        size,
        sc_render::Backend::Auto,
        sc_render::OutputFormat::Rgba8,
    )
    .map_err(|e| e.to_string())?;
    let len = sc_player::timeline_doc(&project).duration();
    let (frame, screen) = renderer
        .render(at_ns.clamp(0, len.max(0)))
        .map_err(|e| e.to_string())?;
    drop(renderer);
    drop(gpu);
    let png = sc_text::encode_png(&sc_core::image::RgbaImage {
        size: frame.size,
        stride: frame.size.w as usize * 4,
        data: frame.data,
    })
    .map_err(|e| e.to_string())?;
    if let Some(parent) = out.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    sc_core::fsio::atomic_write(out, &png).map_err(|e| e.to_string())?;
    Ok((frame.size, screen))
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

#[cfg(test)]
mod tests {
    use super::*;
    use sc_core::project::ProjectState;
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
