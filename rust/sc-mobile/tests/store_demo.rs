mod common;

use std::path::PathBuf;

use common::{Rig, call};
use sc_core::captions::is_caption;
use sc_core::project::{ProjectState, ProjectV1, RedactStyle};
use sc_mobile::store_demo::{BLUR_ID, MAIN_TITLE, TITLE_ID};
use serde_json::json;

#[test]
fn store_demo_makes_an_edited_project_and_a_library() {
    let rig = Rig::new("store-demo");
    let t0 = std::time::Instant::now();
    let item = rig
        .app(
            "debug_make_store_demo",
            json!({ "portrait": true, "fps": 2, "sctrk": true }),
        )
        .expect("store demo");
    eprintln!("store demo in {:?}", t0.elapsed());
    let dir = PathBuf::from(item["dir"].as_str().expect("dir"));
    assert_eq!(item["title"], MAIN_TITLE);
    assert_eq!(item["state"], "finalized");
    let p = ProjectV1::load(&dir).expect("load");
    assert_eq!(p.state, ProjectState::Finalized);

    let ids: Vec<&str> = p.recording.tracks.iter().map(|t| t.id.as_str()).collect();
    assert_eq!(ids, ["screen-000", "mic", "camera"]);
    let screen = p.recording.tracks[0].video.as_ref().expect("video");
    assert_eq!((screen.size_px.w, screen.size_px.h), (1080, 1920));
    assert!(p.missing_files(&dir).is_empty());

    assert_eq!(p.edl.clips.len(), 4, "{:?}", p.edl.clips);
    assert_eq!(p.duration_ns(), Some(34_000_000_000));
    let doc = sc_player::timeline_doc(&p);
    assert_eq!(doc.duration(), 32_900_000_000);

    let title = p.text.iter().find(|t| t.id == TITLE_ID).expect("title");
    assert_eq!(title.content, "Our plan for Q3");
    assert!(title.style.background.is_some(), "a boxed title");
    let captions: Vec<_> = p.text.iter().filter(|t| is_caption(t)).collect();
    assert!(captions.len() >= 8, "{} captions", captions.len());
    let lines: Vec<&str> = captions.iter().map(|c| c.content.as_str()).collect();
    eprintln!("captions: {lines:?}");
    assert!(lines.iter().any(|c| c.starts_with("Hi team")), "{lines:?}");
    assert_eq!(p.redactions.len(), 1);
    assert_eq!(p.redactions[0].id, BLUR_ID);
    assert_eq!(p.redactions[0].style, RedactStyle::Pixelate);
    assert_eq!(p.recording.markers.len(), 2);
    let key = &p.camera_layout.overlays[0].keyframes[0];
    assert!(key.border.is_some() && key.shadow.is_some());

    let lib = rig.app("library", json!({})).expect("library");
    let items = lib["items"].as_array().expect("items");
    let titles: Vec<&str> = items.iter().filter_map(|i| i["title"].as_str()).collect();
    assert_eq!(
        titles,
        [
            MAIN_TITLE,
            "Product walkthrough",
            "Bug report for Sam",
            "Weekly update",
            "Onboarding tips",
            "Pricing page tour"
        ]
    );
    for i in items {
        let d = PathBuf::from(i["dir"].as_str().expect("dir"));
        let p = ProjectV1::load(&d).expect("library project loads");
        assert!(p.missing_files(&d).is_empty(), "{}", p.title);
    }

    let s = rig
        .engine
        .clone()
        .open_editor(dir.to_string_lossy().into())
        .expect("open");
    let st = call(&s, "state", json!({})).expect("state");
    assert_eq!(st["rec_len_ns"], 34_000_000_000i64);
    let poster = rig
        .app(
            "poster",
            json!({ "name": dir.file_name().expect("name").to_string_lossy() }),
        )
        .expect("poster");
    assert!(PathBuf::from(poster["path"].as_str().expect("path")).is_file());
}
